/// What loading config.ts takes next. The TypeScript compiler is about 9 MB of
/// JavaScript run in JavaScriptCore: seconds of a core to start and tens of MB
/// held for as long as it lives. Most people have no config.ts, so it is
/// started only when there is one to compile, and let go when there isn't, and
/// a link that arrives at launch waits only for a config.ts that exists.
public enum ConfigLoadStep: Equatable, Sendable {
    /// No config.ts: nothing runs, links go now, no compiler is kept.
    case absent
    /// config.ts exists and the compiler isn't running yet: start it, then compile.
    case startCompiler
    /// The compiler is being started; its end compiles.
    case waitForCompiler
    /// Compile config.ts with the running compiler.
    case compile
    /// The bundled compiler failed to start: config.ts can't run.
    case compilerFailed

    public static func next(configExists: Bool, compilerReady: Bool, compilerStarting: Bool, compilerFailed: Bool) -> ConfigLoadStep {
        guard configExists else { return .absent }
        if compilerReady { return .compile }
        if compilerFailed { return .compilerFailed }
        return compilerStarting ? .waitForCompiler : .startCompiler
    }
}
