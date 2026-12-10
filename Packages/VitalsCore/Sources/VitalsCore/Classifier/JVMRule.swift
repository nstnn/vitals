/// Recognizes Maven and Gradle JVMs from their command lines. Other Java processes, such as
/// language servers, are not builds.
enum JVMRule {
    static func tool(_ process: ProcessSample) -> JVMTool? {
        guard isJava(process), let arguments = process.arguments else { return nil }
        let line = arguments.joined(separator: " ")
        if line.contains("GradleWorkerMain") || line.contains("Gradle Test Executor") { return .gradleTest }
        if line.contains("org.gradle.") { return .gradle }
        if line.contains("surefire") || line.contains("failsafe") { return .mavenTest }
        if line.contains("plexus-classworlds") || line.contains("/.m2/") { return .maven }
        return nil
    }

    static func isJava(_ process: ProcessSample) -> Bool {
        process.name == "java"
    }
}
