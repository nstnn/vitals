/// Recognizes known macOS services by executable name. Only executables inside the system
/// folders count, so a user's own tool with the same name is not mistaken for one.
enum SystemServiceRule {
    static func service(_ process: ProcessSample) -> SystemService? {
        if let path = process.executablePath, !(path.hasPrefix("/System/") || path.hasPrefix("/usr/")) {
            return nil
        }
        let name = process.name
        if let service = byName[name] { return service }
        if name.hasPrefix("mdworker") { return .spotlight }
        return nil
    }

    private static let byName: [String: SystemService] = [
        "kernel_task": .kernel,
        "WindowServer": .windowServer,
        "mds": .spotlight,
        "mds_stores": .spotlight,
        "mdsync": .spotlight,
        "mdbulkimport": .spotlight,
        "corespotlightd": .spotlight,
        "StorageManagementService": .storageScan,
        "ApplicationsStorageExtension": .storageScan,
        "appleh13camerad": .camera,
        "VDCAssistant": .camera,
        "AppleCameraAssistant": .camera,
        "coreaudiod": .audio,
        "backupd": .timeMachine,
        "backupd-helper": .timeMachine,
    ]
}
