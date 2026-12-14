import Testing
@testable import BetterlinkCore

struct ConfigLoadStepTests {
    @Test func noConfigNeedsNoCompiler() {
        // Even with the compiler running or failed: nothing to compile, links go now.
        for ready in [false, true] { for starting in [false, true] { for failed in [false, true] {
            #expect(ConfigLoadStep.next(configExists: false, compilerReady: ready, compilerStarting: starting, compilerFailed: failed) == .absent)
        } } }
    }

    @Test func configStartsTheCompilerOnce() {
        #expect(ConfigLoadStep.next(configExists: true, compilerReady: false, compilerStarting: false, compilerFailed: false) == .startCompiler)
        #expect(ConfigLoadStep.next(configExists: true, compilerReady: false, compilerStarting: true, compilerFailed: false) == .waitForCompiler)
        #expect(ConfigLoadStep.next(configExists: true, compilerReady: true, compilerStarting: false, compilerFailed: false) == .compile)
    }

    @Test func aFailedCompilerIsNotStartedAgain() {
        #expect(ConfigLoadStep.next(configExists: true, compilerReady: false, compilerStarting: false, compilerFailed: true) == .compilerFailed)
    }
}
