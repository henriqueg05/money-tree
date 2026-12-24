import AppKit
import MoneyCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Developer commands

/// The feature named at this place of the command, or nil for all of them.
@MainActor private func featureArgument(_ i: Int) -> (any Feature)? {
    let args = CommandLine.arguments
    guard i < args.count, !args[i].hasPrefix("-") else { return nil }
    if let f = Features.named(args[i]) { return f }
    let names = Features.all.map(\.name).joined(separator: ", ")
    FileHandle.standardError.write(Data("Unknown feature \"\(args[i])\". Features: \(names)\n".utf8))
    exit(2)
}

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest") {
    exit(MainActor.assumeIsolated { selfTest(only: featureArgument(i + 1)) })
} else if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    MainActor.assumeIsolated { snapshot(args[i + 1], only: featureArgument(i + 2)) }
} else {
    MoneyApp.main()
}
