//
//  PlayerOutputMenu.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import AVKit
import OSLog
import SwiftUI

/// Where the video plays: a menu of AirPlay and Google Cast
struct PlayerOutputMenu: View {
    var onInteraction: () -> Void = {}

    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var airPlay = AirPlayPickerTrigger()

    private var cast: CastController { .shared }

    var body: some View {
        Menu {
            Button {
                onInteraction()
                airPlay.present()
            } label: {
                Label("AirPlay", systemImage: "airplayvideo")
            }
            Button {
                onInteraction()
                cast.presentPicker()
            } label: {
                // Google's Cast icon, as shipped in the Cast SDK
                Label {
                    Text(cast.deviceName ?? "Google Cast")
                } icon: {
                    Image(cast.isConnected ? "GoogleCastConnected" : "GoogleCast")
                }
            }
            if let error = cast.lastError {
                Text(error)
            }
        } label: {
            label
                .playerIconButton()
        }
        // The system picker needs a view on screen to present from
        .background(HiddenRoutePicker(picker: airPlay.view).allowsHitTesting(false))
        .accessibilityLabel(cast.isConnected ? "Google Cast" : "AirPlay")
    }

    @ViewBuilder
    private var label: some View {
        if cast.isConnected {
            Image("GoogleCastConnected")
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "airplayvideo")
                .foregroundStyle(playerManager.handoff.isExternalPlaybackActive ? Color.blue : Color.white)
        }
    }
}

/// Holds an AVRoutePickerView so a menu item can open the AirPlay picker
@MainActor
final class AirPlayPickerTrigger {
    let view: AVRoutePickerView = {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        return picker
    }()

    /// Taps the picker's own button, as AVRoutePickerView has no call to open it; waits for the menu to close first
    func present() {
        Task { @MainActor [view] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let control = Self.firstControl(in: view) else {
                TopiLog.player.error("AirPlay picker has no button to tap")
                return
            }
            // iOS 26 wires the picker to the primary action; older systems to touch up
            let event: UIControl.Event = control.allControlEvents.contains(.primaryActionTriggered) ? .primaryActionTriggered : .touchUpInside
            control.sendActions(for: event)
        }
    }

    private static func firstControl(in view: UIView) -> UIControl? {
        for subview in view.subviews {
            if let control = subview as? UIControl { return control }
            if let control = firstControl(in: subview) { return control }
        }
        return nil
    }
}

private struct HiddenRoutePicker: UIViewRepresentable {
    let picker: AVRoutePickerView

    func makeUIView(context: Context) -> AVRoutePickerView {
        picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}
