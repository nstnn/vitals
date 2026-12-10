/// VitalsCore holds everything except SwiftUI: collectors, the process classifier,
/// diagnosis rules and actions. The app target only renders what this module produces.
///
/// For now the module contains only this namespace, so the app target and
/// `swift test` are wired up before the first collector lands.
public enum VitalsCore {
    /// The module name, checked by the scaffold smoke test.
    public static let moduleName = "VitalsCore"
}
