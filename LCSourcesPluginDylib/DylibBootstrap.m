// Entry point for the dylib edition.
//
// LiveContainer loads global tweaks into every guest app, and — with the
// developer-mode "inject into LiveContainer itself"
// (LCLoadTweaksToSelf) toggle on — into the LiveContainer host process.
// This constructor runs in both cases; the Swift side immediately
// returns unless the host process is LiveContainer itself, so guest
// apps see zero overhead (no timer, no UI, no observers).

#import <Foundation/Foundation.h>

extern void LCSourcesPluginDylibStart(void);

__attribute__((constructor))
static void LCSourcesPluginDylibConstructor(void) {
    LCSourcesPluginDylibStart();
}
