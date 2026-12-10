import AppKit
import SwiftUI
import VitalsCore

extension Level {
    /// Icons and gauges: green, yellow, red.
    var color: Color {
        switch self {
        case .ok: .green
        case .warning: .yellow
        case .critical: .red
        }
    }

    /// Text in the level's colour. Yellow text is hard to read on a light background.
    var textColor: Color {
        switch self {
        case .ok: .secondary
        case .warning: .orange
        case .critical: .red
        }
    }

    var nsColor: NSColor {
        switch self {
        case .ok: .systemGreen
        case .warning: .systemYellow
        case .critical: .systemRed
        }
    }

    var symbolName: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.octagon.fill"
        }
    }
}

extension ProcessGroup {
    /// The row icon for groups that are not apps.
    var symbolName: String {
        switch kind {
        case .claudeSession: "sparkle"
        case .nextBuild: "hammer"
        case .devServer: "server.rack"
        case .jvmBuild: "cup.and.saucer"
        case .app: "app"
        case .other: "gearshape"
        case .systemService:
            switch service {
            case .kernel: "cpu"
            case .windowServer: "macwindow.on.rectangle"
            case .spotlight: "magnifyingglass"
            case .storageScan: "internaldrive"
            case .camera: "camera"
            case .audio: "speaker.wave.2"
            case .timeMachine: "clock.arrow.circlepath"
            case nil: "gearshape"
            }
        }
    }
}
