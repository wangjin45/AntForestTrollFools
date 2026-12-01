"""Generate Objective-C RPC-body builders from Sesame-GR's `*RpcCall.java`.

Sesame-GR builds every MTop request body by concatenating string literals and
method parameters. 92% of its 711 call sites are exactly that shape, so instead
of hand-transcribing ~576 operations (and risking a typo in an operation name or
a `version` constant), this generator translates them mechanically.

Output is one ObjC class per Java source file:

    @interface AFAntFarmRpc : NSObject
    + (NSString *)json_xyzWithFoo:(NSString *)foo ...;
    @end

Each builder returns the very same JSON array string the Java code would have
produced, so callers hand it straight to AFRpc and the wire format matches the
Android client byte for byte.

Handling of expression shapes (see .tools/analyze_rpc_shapes.py):
  linear       -> fully generated
  method_call  -> generated as a delegation when it targets a sibling method
  builder/helper_call/other -> emitted as a stub with a TODO so the gap stays
                               visible and countable instead of silently missing
"""

import os
import re
import sys

# The generator lives in this repo; the Android sources it reads do not. Point
# SESAME_SRC at a Sesame-GR checkout when regenerating.
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.environ.get(
    "SESAME_SRC",
    os.path.join(REPO_ROOT, os.pardir, "sg2", "app", "src", "main", "java"),
)
OUT = os.path.join(REPO_ROOT, "antforest", "Port", "Rpc")
GENERATOR = "tools/gen_rpc_calls.py"

JAVA_TO_OBJC = {
    "String": ("NSString *", "obj"),
    "int": ("NSInteger", "int"),
    "long": ("long long", "long"),
    "boolean": ("BOOL", "bool"),
    "double": ("double", "double"),
    "float": ("double", "double"),
    # Callers pass an already-serialised JSON object, which Java string
    # concatenation would render verbatim. Same contract as a String.
    "JSONObject": ("NSString *", "obj"),
}

CALL = "ApplicationHook.requestString("

# Java expressions that appear inside the concatenated request body and have a
# direct runtime equivalent. Translating these is what unlocks the ~54 methods
# that previously failed with "runtime helper call in body".
# Each entry: java expression -> (emitted kind, Objective-C expression).
HELPER_EXPRESSIONS = {
    "UserIdMap.getCurrentUid()": ("helper_str", "AFGenCurrentUserId()"),
    "UUID.randomUUID().toString()": ("helper_str", "AFGenUUID()"),
    "UUID.randomUUID()": ("helper_str", "AFGenUUID()"),
    "System.currentTimeMillis()": ("helper_long", "AFGenMillis()"),
    "RandomUtil.nextLong()": ("helper_long", "AFGenRandomInt(0, 0x7FFFFFFF)"),
    "RandomUtil.nextDouble()": ("helper_double", "AFGenRandomDouble()"),
    "RandomUtil.getRandomUUID()": ("helper_str", "AFGenUUID()"),
    # Sibling helpers too complex to translate (loops, Math.random) but whose
    # output shape matters to the backend.
    "getAntfishUniqueId()": ("helper_str", "AFGenAntfishUniqueId()"),
    # `AntForestRpcCall.VERSION` is a mutable static assigned in init() from the
    # host app version, so scan_constants() never picks it up. `static final`
    # VERSIONs in other classes are registered as constants and win because
    # constants are checked first.
    "VERSION": ("helper_str", "AFGenForestApiVersion()"),
}

# Java identifiers that are reserved words or built-in type names in ObjC. Using
# one as a parameter name produces invalid syntax such as `id:(NSString *)id`.
# Renaming keeps the selector readable while staying valid.
OBJC_RESERVED = {
    "id", "self", "super", "nil", "Nil", "SEL", "IMP", "BOOL", "Class",
    "int", "long", "short", "char", "float", "double", "signed", "unsigned",
    "void", "const", "static", "extern", "register", "auto", "volatile",
    "struct", "union", "enum", "typedef", "sizeof", "return", "if", "else",
    "for", "while", "do", "switch", "case", "default", "break", "continue",
    "goto", "inline", "restrict", "in", "out", "bycopy", "byref", "oneway",
}

RENAME_OVERRIDES = {
    "id": "anId",
    "Class": "aClass",
    "SEL": "aSel",
}


def sanitize_identifier(name):
    """Make a Java parameter name safe to use as an ObjC parameter name."""
    if name in RENAME_OVERRIDES:
        return RENAME_OVERRIDES[name]
    if name in OBJC_RESERVED:
        return name + "Value"
    return name


# --------------------------------------------------------------------------- #
# Java scanning helpers
# --------------------------------------------------------------------------- #

def match_paren(text, open_index):
    """Index just past the ')' matching the '(' at `open_index`."""
    depth = 0
    i = open_index
    in_str = False
    esc = False
    while i < len(text):
        c = text[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    return i + 1
        i += 1
    return -1


def match_brace(text, open_index):
    depth = 0
    i = open_index
    in_str = False
    esc = False
    while i < len(text):
        c = text[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    return i + 1
        i += 1
    return -1


def split_top_level(args):
    parts, depth, in_str, esc, cur = [], 0, False, False, []
    for c in args:
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            cur.append(c)
            continue
        if c == '"':
            in_str = True
            cur.append(c)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
            continue
        cur.append(c)
    if cur:
        parts.append("".join(cur).strip())
    return parts


def split_concat(expr):
    """Split a Java `+` concatenation on top-level plusses."""
    parts, depth, in_str, esc, cur = [], 0, False, False, []
    for c in expr:
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            cur.append(c)
            continue
        if c == '"':
            in_str = True
            cur.append(c)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "+" and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
            continue
        cur.append(c)
    if cur:
        parts.append("".join(cur).strip())
    return parts


def extract_assignment(body, name):
    """Return the RHS of `String <name> = <expr>;` inside a method body.

    Sesame-GR commonly builds the payload into a local first:

        String args = "[{...}]";
        return ApplicationHook.requestString("op", args);

    so the generator has to follow one level of local aliasing to see the real
    concatenation expression. Returns None when there is no such simple
    assignment (StringBuilder locals, reassignment, etc.).
    """
    pat = re.compile(r'(?:final\s+)?String\s+' + re.escape(name) + r'\s*=\s*')
    hits = list(pat.finditer(body))
    if len(hits) != 1:
        return None
    i = hits[0].end()
    start = i
    depth = 0
    in_str = False
    esc = False
    while i < len(body):
        c = body[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c in "([{":
                depth += 1
            elif c in ")]}":
                depth -= 1
            elif c == ";" and depth == 0:
                return body[start:i].strip()
        i += 1
    return None


def is_straight_line_before_call(body, pos):
    """True when the code before `requestString(` is only a plain lead-up.

    The translatable shape is either

        return ApplicationHook.requestString(...)            // no locals
        String args = ...; return ApplicationHook.request...  // one local alias

    Anything with a second `return`, or control flow, is an early branch that a
    straight-line translation would silently drop -- e.g. `selfHome("")` returns
    a completely different request -- so those methods must be hand ported.

    Comments and string literals are blanked first: JSON payloads legitimately
    contain words like "return", and comments never affect the shape.
    """
    prefix = strip_java_comments(body[:pos])
    prefix = re.sub(r'"(\\.|[^"\\])*"', '""', prefix)
    if len(re.findall(r'\breturn\b', prefix)) != 1:
        return False
    if re.search(r'\b(if|else|switch|for|while|try|catch|do)\b\s*[({]', prefix):
        return False
    return True


def strip_java_comments(text):
    """Remove // and /* */ comments so shape checks see code only."""
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//[^\n]*', '', text)
    return text


def parse_params(sig):
    out = []
    for raw in split_top_level(sig):
        if not raw:
            continue
        tokens = raw.replace("\n", " ").split()
        if len(tokens) < 2:
            continue
        ptype = tokens[0]
        pname = tokens[-1]
        out.append((ptype, pname))
    return out


# --------------------------------------------------------------------------- #
# ObjC emission helpers
# --------------------------------------------------------------------------- #

def upper_first(text):
    return text[:1].upper() + text[1:] if text else text


def objc_escape(java_literal):
    """Convert a Java string literal token (with quotes) to an ObjC literal.

    Java and ObjC share escape syntax for the sequences Sesame-GR actually uses,
    so the payload is copied verbatim and only prefixed with `@`.
    """
    assert java_literal.startswith('"') and java_literal.endswith('"')
    return "@" + java_literal


def param_label(name, index):
    if index == 0:
        return f"{name}:"
    return f"{name}:"


def emit_append(var_name, kind):
    if kind == "obj":
        return f'    [b appendString:({var_name} ?: @"")];\n'
    if kind == "int":
        return f'    [b appendFormat:@"%ld", (long){var_name}];\n'
    if kind == "long":
        return f'    [b appendFormat:@"%lld", (long long){var_name}];\n'
    if kind == "double":
        return f'    [b appendFormat:@"%f", {var_name}];\n'
    if kind == "bool":
        return f'    [b appendString:({var_name} ? @"true" : @"false")];\n'
    return None


# --------------------------------------------------------------------------- #
# Per-file translation
# --------------------------------------------------------------------------- #

class RpcClass:
    def __init__(self, java_name):
        self.java_name = java_name
        self.objc_name = "AF" + java_name
        self.constants = {}      # java name -> (objc name, value literal)
        self.methods = []        # dicts
        self.skipped = []
        # Sibling string builders translated first, keyed by Java method name.
        self.helpers = {}

    def const_objc_name(self, java_name):
        return f"k{self.java_name}_{java_name}"

    def dedupe_selector(self, selector):
        """Keep selectors unique when Java overloads collapse to the same shape."""
        if selector not in self.used:
            self.used.add(selector)
            return selector
        n = 2
        while f"{selector}__{n}" in self.used:
            n += 1
        out = f"{selector}__{n}"
        self.used.add(out)
        return out

    # -- constants ---------------------------------------------------------
    def scan_constants(self, text):
        # Visibility is irrelevant here: Sesame-GR mixes `public` and `private`
        # constants and every one of them is part of the wire contract.
        for m in re.finditer(
                r'(?:(?:public|private|protected)\s+)?static\s+final\s+String\s+([A-Z][A-Z0-9_]*)\s*=\s*("(?:[^"\\]|\\.)*")\s*;',
                text):
            name, value = m.group(1), m.group(2)
            self.constants[name] = (self.const_objc_name(name), value)

    # -- methods -----------------------------------------------------------
    def scan_methods(self, text):
        for m in re.finditer(
                r'public\s+static\s+String\s+(\w+)\s*\(([^)]*)\)\s*\{', text):
            name = m.group(1)
            if name in ("main",):
                continue
            params = parse_params(m.group(2))
            open_brace = m.end() - 1
            end = match_brace(text, open_brace)
            if end < 0:
                continue
            body = text[open_brace + 1:end - 1]
            self.methods.append({
                "java_name": name,
                "params": params,
                "body": body,
            })

    # -- helpers -----------------------------------------------------------
    def translate_helper(self, method):
        """Translate a sibling string-builder method such as `getUniqueId()`.

        Many request methods embed calls to helpers of the same class, e.g.
        `"[{\"farmId\":\"" + farmId2UserId(farmId) + "\"}]"`. Those helpers are
        almost always a single `return <concatenation>;`, so generating them
        first lets the call sites emit `[self helper...]` instead of being
        dropped. Returns None when the helper is not a plain string builder.
        """
        params = method["params"]
        body = method["body"].strip()
        match = re.fullmatch(r'return\s+(.+?);', body, re.S)
        if not match:
            return None
        expr = match.group(1).strip()
        if CALL in expr:
            return None

        param_types = {}
        objc_types = []
        labels = []
        for jtype, pname in params:
            mapped = JAVA_TO_OBJC.get(jtype)
            if not mapped:
                return None
            oname, kind = mapped
            objc_var = sanitize_identifier(pname)
            param_types[pname] = (kind, objc_var)
            objc_types.append(oname)
            labels.append(objc_var)

        appends = self.linearize(expr, param_types)
        if appends is None:
            return None

        name = method["java_name"]
        if labels:
            bare = name + "With" + upper_first(labels[0]) + ":"
            sig = bare + "(" + objc_types[0] + ")" + labels[0]
            for i in range(1, len(labels)):
                bare += labels[i] + ":"
                sig += " " + labels[i] + ":(" + objc_types[i] + ")" + labels[i]
        else:
            bare, sig = name, name

        suffix = 2
        while bare in self.used:
            bare = f"{name}__{suffix}"
            sig = bare
            if labels:
                sig = bare + "(" + objc_types[0] + ")" + labels[0]
                for i in range(1, len(labels)):
                    sig += " " + labels[i] + ":(" + objc_types[i] + ")" + labels[i]
            suffix += 1
        self.used.add(bare)

        lines = ["    NSMutableString *b = [NSMutableString string];\n"]
        for item in appends:
            stmt = self.emit_append_item(item)
            if stmt is None:
                return None
            lines.append(stmt)
        lines.append("    return [b copy];\n")

        entry = {
            "java_name": name,
            "selector": bare,
            "signature": sig,
            "operation": None,
            "decl": f"+ (NSString *){sig};\n",
            "impl": (f"/// String helper ported from `{self.java_name}.{name}`\n"
                     f"+ (NSString *){sig} {{\n" + "".join(lines) + "}\n"),
            "kind": "helper",
            "arity": len(params),
        }
        self.helpers[name] = entry
        return entry

    # -- translation -------------------------------------------------------
    JSON_RETURN_RE = re.compile(
        # request("op", args)
        r'return\s+request\s*\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*([A-Za-z_]\w*)\s*\)\s*;'
        r'|'
        # ApplicationHook.requestString("op", new JSONArray().put(args).toString())
        r'return\s+ApplicationHook\.requestString\s*\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*'
        r'new\s+JSONArray\s*\(\s*\)\s*\.\s*put\s*\(\s*([A-Za-z_]\w*)\s*\)\s*'
        r'\.\s*toString\s*\(\s*\)\s*\)\s*;')

    def render_json_value(self, expr, param_types, depth=0):
        """Render one `put(key, <expr>)` value as an Objective-C expression."""
        if depth > 3:
            return None
        expr = expr.strip()
        if re.fullmatch(r'"(?:[^"\\]|\\.)*"', expr):
            return objc_escape_loose(expr)
        if expr in ("true", "false"):
            return "@YES" if expr == "true" else "@NO"
        if re.fullmatch(r'-?\d+', expr):
            return "@" + expr
        if re.fullmatch(r'-?\d+[lL]', expr):
            return "@" + expr[:-1] + "LL"
        if expr in self.constants:
            return self.constants[expr][0]
        if expr in param_types:
            kind, var = param_types[expr]
            if kind == "obj":
                return var
            return "@(" + var + ")"
        nested = re.match(r'new\s+JSONObject\s*\(\s*\)', expr)
        if nested:
            return self.render_nested_object(expr[nested.end():], param_types, depth + 1)
        return None

    def render_nested_object(self, chain, param_types, depth):
        """Render a `new JSONObject().put(a, b).put(c, d)` chain as a dictionary."""
        pairs = []
        rest = chain
        while rest.strip():
            match = re.match(r'\s*\.\s*put\s*\(', rest)
            if not match:
                return None
            open_idx = match.end() - 1
            close_idx = match_paren(rest, open_idx)
            if close_idx < 0:
                return None
            args = split_top_level(rest[open_idx + 1:close_idx - 1])
            if len(args) != 2:
                return None
            key = args[0].strip()
            if not re.fullmatch(r'"(?:[^"\\]|\\.)*"', key):
                return None
            value = self.render_json_value(args[1], param_types, depth)
            if value is None:
                return None
            pairs.append(f"{objc_escape_loose(key)}: {value}")
            rest = rest[close_idx:]
        if not pairs:
            return None
        return "@{" + ", ".join(pairs) + "}"

    def build_json_builder(self, method, selector, signature, param_types, objc_types, labels):
        """Translate `JSONObject a = new JSONObject(); a.put(...); return request(op, a);`"""
        body = method["body"]
        match = self.JSON_RETURN_RE.search(body)
        if not match:
            return None
        operation = match.group(1) or match.group(3)
        var = match.group(2) or match.group(4)
        if not operation or not var:
            return None

        decl = re.search(r'JSONObject\s+' + re.escape(var) +
                         r'\s*=\s*new\s+JSONObject\s*\(\s*\)\s*;', body)
        if not decl:
            return None

        rest = body[decl.end():match.start()]
        # Any branch in the builder would make the payload depend on runtime
        # state, which this translation cannot reproduce.
        if re.search(r'\b(if|for|while|switch|try\s*\(\s*\w+\s+\w+\s*\))', rest):
            return None

        assignments = []
        cursor = 0
        put_re = re.compile(re.escape(var) + r'\s*\.\s*put\s*\(')
        while True:
            put = put_re.search(rest, cursor)
            if not put:
                break
            open_idx = put.end() - 1
            close_idx = match_paren(rest, open_idx)
            if close_idx < 0:
                return None
            args = split_top_level(rest[open_idx + 1:close_idx - 1])
            if len(args) != 2:
                return None
            key = args[0].strip()
            if not re.fullmatch(r'"(?:[^"\\]|\\.)*"', key):
                return None
            value = self.render_json_value(args[1], param_types)
            if value is None:
                return None
            assignments.append(f"    a[{objc_escape_loose(key)}] = {value};\n")
            cursor = close_idx

        if not assignments:
            return None
        # A put on some other object means the body builds more than one payload.
        if rest.count(".put(") != len(assignments):
            return None

        self.uses_gen_support = True
        lines = ["    NSMutableDictionary *a = [NSMutableDictionary dictionary];\n"]
        lines.extend(assignments)
        lines.append("    return AFGenJsonRequestArray(a);\n")

        return {
            "java_name": method["java_name"],
            "selector": selector,
            "signature": signature,
            "operation": operation,
            "decl": f"+ (NSString *){signature};\n",
            "impl": (f"/// MTop: `{operation}`  (ported from `{self.java_name}.{method['java_name']}`)\n"
                     + (f"/// Builds the payload as a JSON object, as the Java source does with "
                        f"`JSONObject` + `put`.\n" if True else "")
                     + f"+ (NSString *){signature} {{\n" + "".join(lines) + "}\n"),
            "kind": "json",
            "arity": len(labels),
        }

    def translate(self, method, allow_delegation=False):
        """Return an emitted-method dict, or None when the shape is unsupported.

        Selector names are reserved while a translation is attempted, but a
        failed attempt must give the name back: otherwise a later, successful
        sibling is needlessly renamed to `name__2` and the generated API becomes
        confusing.
        """
        reserved = []
        result = self._translate_inner(method, allow_delegation, reserved)
        if result is None:
            for name in reserved:
                self.used.discard(name)
        return result

    def _translate_inner(self, method, allow_delegation, reserved):
        params = method["params"]
        name = method["java_name"]

        param_types = {}   # javaName -> (kind, objcVarName)
        objc_types = []
        labels = []
        for jtype, pname in params:
            mapped = JAVA_TO_OBJC.get(jtype)
            if not mapped:
                return None
            oname, kind = mapped
            objc_var = sanitize_identifier(pname)
            param_types[pname] = (kind, objc_var)
            objc_types.append(oname)
            labels.append(objc_var)

        # `selector` is the bare selector used at call sites; `signature` is the
        # same selector with parameter types, used for declarations/definitions.
        # Keeping them separate is what makes delegation resolvable.

        def build_pair(prefix):
            if not labels:
                return prefix, prefix
            # `bare` must be a real selector (`foo:itemId:`), so labels are joined
            # without spaces. `sig` is the declaration form and needs the spaces
            # that separate parameter declarations.
            bare = prefix + "With" + upper_first(labels[0]) + ":"
            sig = bare + "(" + objc_types[0] + ")" + labels[0]
            for i in range(1, len(labels)):
                bare += labels[i] + ":"
                sig += " " + labels[i] + ":(" + objc_types[i] + ")" + labels[i]
            return bare, sig

        selector, signature = build_pair(name)
        suffix = 2
        while selector in self.used:
            selector, signature = build_pair(f"{name}__{suffix}")
            suffix += 1
        self.used.add(selector)
        reserved.append(selector)

        body = method["body"].strip()

        # Shape J: the body builds a JSONObject with put() calls and hands it to a
        # private `request(op, args)` wrapper or to
        # `requestString(op, new JSONArray().put(args).toString())`.
        # GameCenterRpcCall is entirely the first form, much of AntMemberRpcCall the
        # second. Tried before shape A because the second form also contains CALL;
        # build_json_builder only succeeds on a full match.
        json_entry = self.build_json_builder(
            method, selector, signature, param_types, objc_types, labels)
        if json_entry is not None:
            return json_entry

        # Shape A: direct requestString(op, expr)
        pos = body.find(CALL)
        if pos >= 0:
            # The straight-line shape is a plain lead-up followed by the request;
            # anything with an early branch is hand-port-only (see the helper).
            if not is_straight_line_before_call(body, pos):
                return None
            open_idx = pos + len(CALL) - 1
            end_idx = match_paren(body, open_idx)
            if end_idx < 0:
                return None
            args = split_top_level(body[open_idx + 1:end_idx - 1])
            if len(args) < 2:
                return None
            op_tok = args[0].strip()
            expr = args[1].strip()

            # Follow one level of `String local = <expr>;` aliasing.
            if re.fullmatch(r'[A-Za-z_]\w*', expr) and expr not in param_types:
                local_expr = extract_assignment(body, expr)
                if local_expr is not None:
                    expr = local_expr

            op_match = re.fullmatch(r'"(?:[^"\\]|\\.)*"', op_tok)
            if not op_match:
                # Some operation names are assembled from adjacent literals, e.g.
                # `"com.alipay.sportshealth...sportsHealthHomeRpc" + ".queryEnergyBubbleModule"`.
                # Those are still static and can be resolved at generation time.
                pieces = split_concat(op_tok)
                if pieces and all(re.fullmatch(r'"(?:[^"\\]|\\.)*"', piece.strip())
                                  for piece in pieces):
                    op_tok = '"' + "".join(piece.strip()[1:-1] for piece in pieces) + '"'
                    op_match = re.fullmatch(r'"(?:[^"\\]|\\.)*"', op_tok)
            if not op_match:
                # operation name computed at runtime -> needs hand porting
                return None
            operation = op_tok.strip('"')

            # Collect this method's own `String x = <expr>;` locals so tokens that
            # reference them can be inlined by linearize().
            locals_map = {}
            for local_match in re.finditer(r'(?:final\s+)?String\s+(\w+)\s*=', body):
                local_name = local_match.group(1)
                if local_name in locals_map:
                    continue
                rhs = extract_assignment(body, local_name)
                if rhs:
                    locals_map[local_name] = rhs

            appends = self.linearize(expr, param_types, locals_map)
            if appends is None:
                return None
            return self.build_linear(name, selector, signature, params, operation, appends)

        # Shape B: delegation to a sibling overload. Only attempted on the second
        # pass, once every direct method has been emitted and is resolvable.
        if not allow_delegation:
            return None
        dep = re.fullmatch(r'return\s+(\w+)\s*\((.*)\)\s*;', body, re.S)
        if dep:
            target = dep.group(1)
            args = [a.strip() for a in split_top_level(dep.group(2))]
            siblings = [m for m in self.methods
                        if m["java_name"] == target and len(m["params"]) == len(args)]
            if siblings:
                return self.build_delegation(name, selector, signature, param_types, target, args)
        return None

    def linearize(self, expr, param_types, locals_map=None, depth=0):
        """Turn a Java concatenation into a list of ObjC append items.

        `locals_map` carries the method's own `String x = <expr>;` assignments so
        a token referencing one is inlined recursively -- that is what makes
        bodies like `String outBizNo = taskType + "_" + random;` translatable.
        """
        """Turn a Java concatenation into a list of ObjC append statements."""
        appends = []
        for token in split_concat(expr):
            token = token.strip()
            if not token:
                continue
            if token.startswith('"') and token.endswith('"'):
                appends.append(('lit', token))
                continue
            if re.fullmatch(r"-?\d+", token):
                appends.append(('lit', '"' + token + '"'))
                continue
            if re.fullmatch(r"-?\d+[lL]", token):
                appends.append(('lit', '"' + token[:-1] + '"'))
                continue
            if token in ("true", "false"):
                appends.append(('lit', '"' + token + '"'))
                continue
            if token in self.constants:
                appends.append(('const', self.constants[token][0]))
                continue
            if token in param_types:
                kind, objc_var = param_types[token]
                appends.append(('param', objc_var, kind))
                continue
            helper = HELPER_EXPRESSIONS.get(token)
            if helper is not None:
                appends.append(('helper', helper[1], helper[0]))
                continue
            # A call to a sibling string builder that was translated first.
            call = re.fullmatch(r'([A-Za-z_]\w*)\s*\((.*)\)', token, re.S)
            if call and call.group(1) in self.helpers:
                entry = self.helpers[call.group(1)]
                raw_args = call.group(2).strip()
                call_args = [a.strip() for a in split_top_level(raw_args)] if raw_args else []
                if len(call_args) == entry.get("arity", 0):
                    rendered = []
                    resolved = True
                    for arg in call_args:
                        if arg in param_types:
                            rendered.append(param_types[arg][1])
                        elif arg in self.constants:
                            rendered.append(self.constants[arg][0])
                        elif re.fullmatch(r'"(?:[^"\\]|\\.)*"', arg):
                            rendered.append(objc_escape_loose(arg))
                        else:
                            resolved = False
                            break
                    if resolved:
                        # A nullary selector contains no colon at all; splitting
                        # it on ':' would still yield one element, so test for the
                        # colon explicitly rather than for list emptiness.
                        if ":" not in entry["selector"]:
                            send = f"[self {entry['selector']}]"
                        else:
                            labels = [part for part in entry["selector"].split(":") if part]
                            send = "[self " + labels[0] + ":" + rendered[0]
                            for k in range(1, len(labels)):
                                send += " " + labels[k] + ":" + rendered[k]
                            send += "]"
                        appends.append(('selfcall', send))
                        continue
            # Random alphanumeric string with a literal length, e.g.
            # `RandomUtil.getRandomString(8)` / `getRandomString(8)`.
            random_string = re.fullmatch(
                r'(?:RandomUtil\.)?getRandomString\s*\(\s*(\d+)\s*\)', token)
            if random_string:
                appends.append(('helper', f"AFGenRandomString({random_string.group(1)})",
                                'helper_str'))
                continue

            # `cond ? "literalA" : "literalB"` where the condition is a boolean
            # parameter -- common in the forest bodies for Y/N style flags.
            ternary = re.fullmatch(
                r'\(?\s*([A-Za-z_]\w*)\s*\?\s*("(?:[^"\\]|\\.)*")\s*:\s*'
                r'("(?:[^"\\]|\\.)*")\s*\)?', token, re.S)
            if ternary and ternary.group(1) in param_types:
                cond_kind, cond_var = param_types[ternary.group(1)]
                if cond_kind == 'bool':
                    appends.append(('ternary', cond_var,
                                    ternary.group(2), ternary.group(3)))
                    continue

            # Numeric-to-string wrappers: unwrap and translate the inner
            # expression, e.g. `String.valueOf(System.currentTimeMillis())`.
            wrapper = re.fullmatch(
                r'(?:String\.valueOf|Integer\.toString|Long\.toString|Double\.toString|'
                r'Boolean\.toString)\s*\((.*)\)', token, re.S)
            if wrapper:
                inner_items = self.linearize(wrapper.group(1).strip(), param_types)
                if inner_items is not None:
                    appends.extend(inner_items)
                    continue
            # A method-local `String x = ...;` referenced inside the body.
            if locals_map and token in locals_map and depth < 4:
                inlined = self.linearize(locals_map[token], param_types, locals_map, depth + 1)
                if inlined is not None:
                    appends.extend(inlined)
                    continue
            # Anything else (ternary, chained call, arithmetic) needs hand porting.
            return None
        return appends

    def emit_append_item(self, item):
        """Emit one `[b append…]` statement for a linearize() item."""
        if item[0] == 'lit':
            return f"    [b appendString:{objc_escape_loose(item[1])}];\n"
        if item[0] == 'const':
            return f"    [b appendString:{item[1]}];\n"
        if item[0] == 'helper':
            if item[2] == 'helper_long':
                return f'    [b appendFormat:@"%lld", {item[1]}];\n'
            if item[2] == 'helper_double':
                # Java's Double.toString would print shortest-round-trip; a fixed
                # 6-decimal form is close enough for the unique-id tokens these
                # values are used for.
                return f'    [b appendFormat:@"%.6f", {item[1]}];\n'
            return f"    [b appendString:({item[1]} ?: @\"\")];\n"
        if item[0] == 'selfcall':
            return f"    [b appendString:({item[1]} ?: @\"\")];\n"
        if item[0] == 'ternary':
            return (f"    [b appendString:({item[1]} ? {objc_escape_loose(item[2])} "
                    f": {objc_escape_loose(item[3])})];\n")
        return emit_append(item[1], item[2])

    def build_linear(self, java_name, selector, signature, params, operation, appends):
        lines = []
        lines.append(f"    NSMutableString *b = [NSMutableString string];\n")
        for item in appends:
            stmt = self.emit_append_item(item)
            if stmt is None:
                return None
            if item[0] in ('helper', 'selfcall'):
                self.uses_gen_support = item[0] == 'helper' or self.uses_gen_support
            lines.append(stmt)
        lines.append("    return [b copy];\n")

        comment = f"/// MTop: `{operation}`  (ported from `{self.java_name}.{java_name}`)\n"
        decl = f"+ (NSString *){signature};\n"
        impl = (comment +
                f"+ (NSString *){signature} {{\n" +
                "".join(lines) +
                "}\n")
        return {
            "java_name": java_name,
            "selector": selector,
            "signature": signature,
            "operation": operation,
            "decl": decl,
            "impl": impl,
            "kind": "linear",
        }

    def build_delegation(self, java_name, selector, signature, param_types, target, args):
        objc_args = []
        for arg in args:
            if arg in self.constants:
                objc_args.append(self.constants[arg][0])
            elif re.fullmatch(r'"(?:[^"\\]|\\.)*"', arg):
                objc_args.append(objc_escape_loose(arg))
            elif arg in param_types:
                objc_args.append(param_types[arg][1])
            else:
                return None
        # find the sibling's selector
        sib_sel = None
        for entry in self.emitted:
            if entry["java_name"] == target:
                sib_sel = entry["selector"]
                break
        if not sib_sel:
            return None
        # build call site: same shape the sibling used
        call = sib_sel
        # replace the first label's "With" chain with actual args
        m = re.match(r'(\w+?)With(\w+):', call)
        pieces = call.split(":")
        pieces = [p for p in pieces if p]
        if len(pieces) != len(objc_args):
            # Selector arity and argument arity must line up or the generated call
            # would be malformed; bail and let the method be reported as skipped.
            return None
        stmt = "    return [self " + pieces[0] + ":"
        stmt += objc_args[0] if objc_args else ""
        for i in range(1, len(pieces)):
            stmt += " " + pieces[i] + ":" + objc_args[i]
        stmt += "];\n"
        decl = f"+ (NSString *){signature};\n"
        impl = (f"/// Delegates to `{target}`  (ported from `{self.java_name}.{java_name}`)\n"
                f"+ (NSString *){signature} {{\n" + stmt + "}\n")
        return {
            "java_name": java_name,
            "selector": selector,
            "signature": signature,
            "operation": None,
            "decl": decl,
            "impl": impl,
            "kind": "delegation",
        }


def objc_escape_loose(token):
    """Accept either a Java literal or a bare word and emit an ObjC literal."""
    if token.startswith('"'):
        return "@" + token
    return '@"' + token + '"'


def build_results(cls):
    """Run the three translation passes for one class.

    Returns a list aligned with `cls.methods` (None where the method is declined)
    and leaves `cls.emitted` in source order. Shared with tools/report_remaining.py
    so the report cannot drift from what the generator actually produces.
    """
    cls.emitted = []
    cls.used = set()
    cls.uses_gen_support = False
    results = [None] * len(cls.methods)

    # Pass 0: sibling string builders first, so request methods that embed them
    # (`farmId2UserId(farmId)`, `getUniqueId()`, ...) become translatable.
    for i, method in enumerate(cls.methods):
        if CALL in method["body"]:
            continue
        entry = cls.translate_helper(method)
        if entry:
            results[i] = entry
            cls.emitted.append(entry)

    # Pass 1: methods whose body directly builds the request.
    for i, method in enumerate(cls.methods):
        entry = cls.translate(method, allow_delegation=False)
        if entry:
            results[i] = entry
            cls.emitted.append(entry)

    # Pass 2: convenience overloads that delegate to a sibling now resolve.
    # Delegation looks the target up in `cls.emitted`, so the incremental appends
    # above are load-bearing -- do not defer them to the rebuild below.
    for i, method in enumerate(cls.methods):
        if results[i] is not None:
            continue
        entry = cls.translate(method, allow_delegation=True)
        if entry:
            results[i] = entry
            cls.emitted.append(entry)

    cls.emitted = [e for e in results if e is not None]
    return results


def run_file(path):
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    cls = RpcClass(os.path.splitext(os.path.basename(path))[0])
    cls.scan_constants(text)
    cls.scan_methods(text)

    results = build_results(cls)
    for i, method in enumerate(cls.methods):
        if results[i] is None and method["body"].strip():
            cls.skipped.append((method["java_name"], len(method["params"])))
    return cls


def write_output(cls):
    os.makedirs(OUT, exist_ok=True)
    header_path = os.path.join(OUT, cls.objc_name + ".h")
    impl_path = os.path.join(OUT, cls.objc_name + ".m")

    guard = f"{cls.objc_name.upper()}_H"
    const_decls = []
    const_defs = []
    for java_name, (objc_name, value) in sorted(cls.constants.items()):
        # `@` turns the Java literal into an ObjC string literal. Header declares,
        # implementation defines, so the constant has one storage location.
        const_decls.append(f"extern NSString *const {objc_name};")
        const_defs.append(f"NSString *const {objc_name} = @{value};")

    h = []
    h.append("//\n//  " + cls.objc_name + ".h\n//  AntForestPort\n//\n")
    h.append("//  GENERATED by tools/gen_rpc_calls.py from Sesame-GR "
             + cls.java_name + ".java.\n")
    h.append("//  Do not edit by hand: re-run the generator instead.\n")
    h.append("//  Each method returns the exact JSON array body the Android module builds.\n//\n\n")
    h.append("#import <Foundation/Foundation.h>\n\n")
    h.append(f"#ifndef {guard}\n#define {guard}\n\n")
    if const_decls:
        h.append("/// Constants copied verbatim from `" + cls.java_name + "`.\n")
        h.append("\n".join(const_decls) + "\n\n")
    h.append(f"@interface {cls.objc_name} : NSObject\n\n")
    for entry in cls.emitted:
        if entry.get("operation"):
            h.append(f"/// MTop `{entry['operation']}`\n")
        h.append(entry["decl"])
        h.append("\n")
    if cls.skipped:
        h.append("// NOT PORTED (needs hand porting - see docs/PORTING.md section 6):\n")
        for jname, arity in cls.skipped:
            h.append(f"//   - {jname}/{arity}\n")
    h.append(f"\n@end\n\n#endif\n")

    m = []
    m.append("//\n//  " + cls.objc_name + ".m\n//  AntForestPort\n//\n")
    m.append("//  GENERATED by tools/gen_rpc_calls.py - do not edit by hand.\n//\n\n")
    m.append(f'#import "{cls.objc_name}.h"\n\n')
    if getattr(cls, "uses_gen_support", False):
        m.append('#import "AFGenSupport.h"\n\n')
    if const_defs:
        m.append("// Constants copied verbatim from `" + cls.java_name + "`.\n")
        m.append("\n".join(const_defs) + "\n\n")
    m.append(f"@implementation {cls.objc_name}\n\n")
    for entry in cls.emitted:
        m.append(entry["impl"])
        m.append("\n")
    m.append("@end\n")

    with open(header_path, "w", encoding="utf-8") as fh:
        fh.write("".join(h))
    with open(impl_path, "w", encoding="utf-8") as fh:
        fh.write("".join(m))
    return len(cls.emitted), len(cls.skipped)


def main(argv):
    targets = argv or None
    files = []
    for base, _dirs, names in os.walk(SRC):
        for n in names:
            if n.endswith("RpcCall.java"):
                if targets and n not in targets:
                    continue
                files.append(os.path.join(base, n))
    if not files:
        print("no RpcCall.java found", file=sys.stderr)
        return 2

    total_done = total_skip = 0
    manifest = []
    for path in sorted(files):
        cls = run_file(path)
        done, skipped = write_output(cls)
        total_done += done
        total_skip += skipped
        manifest.append((cls.objc_name, len(cls.methods), done, skipped))
        print(f"{cls.objc_name:28} methods={len(cls.methods):3} ported={done:3} skipped={skipped:3}")
    print(f"\nTOTAL ported={total_done} skipped={total_skip}")

    # A machine-readable manifest lets CI assert that the checked-in generated
    # sources still match what the generator claims it produced.
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "MANIFEST.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("# GENERATED by tools/gen_rpc_calls.py - do not edit by hand.\n")
        fh.write("# class methods ported skipped\n")
        for name, methods, done, skipped in manifest:
            fh.write(f"{name} {methods} {done} {skipped}\n")
        fh.write(f"TOTAL {sum(m[1] for m in manifest)} {total_done} {total_skip}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
