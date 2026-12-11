//
//  ChannelHandle.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

enum ChannelHandle {
    /// Formats a channel handle for display. Channel parsers store handles
    /// without the "@", but the signed-in account's handle already has one.
    static func display(_ handle: String) -> String {
        handle.hasPrefix("@") ? handle : "@\(handle)"
    }
}
