//
//  TopiFiles.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// Topi's Documents folder, which the Files app shows under On My iPhone > Topi
nonisolated enum TopiFiles {
    /// Makes the folders up front so they show in the Files app; Player is SwiftyTube's player cache
    static func ensureDirectories() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        for name in ["Downloads", "Player"] {
            try? FileManager.default.createDirectory(at: documents.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
        }
    }
}
