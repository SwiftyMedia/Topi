//
//  DownloadBackgroundActivity.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import BackgroundTasks
import UIKit

/// Keeps downloads going after Topi leaves the screen: a continued processing task with the system's progress banner, else a plain background task
@MainActor
final class DownloadBackgroundActivity {
    /// The system took the time back (or the user stopped it in the banner)
    var onExpire: (() -> Void)?

    private var task: BGContinuedProcessingTask?
    private var isRequested = false
    private var appTask: UIBackgroundTaskIdentifier = .invalid

    func update(fraction: Double, title: String, subtitle: String) {
        if appTask == .invalid {
            appTask = UIApplication.shared.beginBackgroundTask(withName: "Downloads") { [weak self] in
                MainActor.assumeIsolated { self?.endAppTask() }
            }
        }
        if !isRequested {
            submit(title: title, subtitle: subtitle)
        }
        guard let task else { return }
        task.progress.completedUnitCount = Int64((min(max(fraction, 0), 1) * 1000).rounded())
        if title != task.title || subtitle != task.subtitle {
            task.updateTitle(title, subtitle: subtitle)
        }
    }

    /// Nothing left to fetch
    func finish() {
        task?.progress.completedUnitCount = task?.progress.totalUnitCount ?? 0
        task?.setTaskCompleted(success: true)
        task = nil
        isRequested = false
        endAppTask()
    }

    private func submit(title: String, subtitle: String) {
        guard UIApplication.shared.applicationState == .active,
              let bundleId = Bundle.main.bundleIdentifier else { return }
        isRequested = true
        // Info.plist allows "<bundle id>.downloads.*"
        let identifier = "\(bundleId).downloads.\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.began(task)
            }
        }
        guard registered else {
            TopiLog.downloads.error("Couldn’t register the background download task")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            TopiLog.downloads.warning("Background download task refused: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func began(_ task: BGContinuedProcessingTask) {
        guard isRequested else {
            // Everything finished before the system started it
            task.setTaskCompleted(success: true)
            return
        }
        self.task = task
        task.progress.totalUnitCount = 1000
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired() }
        }
    }

    private func expired() {
        task?.setTaskCompleted(success: false)
        task = nil
        TopiLog.downloads.warning("Background download time ran out")
        onExpire?()
    }

    private func endAppTask() {
        guard appTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(appTask)
        appTask = .invalid
    }
}
