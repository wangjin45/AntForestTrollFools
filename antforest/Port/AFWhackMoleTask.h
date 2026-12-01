//
//  AFWhackMoleTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antForest/WhackMole.java`, compatible mode.
//
//  Upstream has two modes; the "compatible" one is a straight sequence of start
//  -> hit every mole that carries an energy bubble -> settle, which is what this
//  ports. The "aggressive" mode drives a timed loop and is not ported.
//
//  Two request bodies are hand-written because their Java signatures take a
//  List<String>, which the generator declines (see the NOT PORTED list in
//  AFAntForestRpcCall.h). The exact JSON shape is copied from AntForestRpcCall.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFWhackMoleTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
