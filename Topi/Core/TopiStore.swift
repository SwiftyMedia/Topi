//
//  TopiStore.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import CoreData
import Foundation
import OSLog
import SwiftyTube

/// Core Data storage for what grows as you watch: watch history and where
/// each video was left off. Small preferences stay in `UserDefaults`.
///
/// Reads happen once, at launch, into the in-memory lists the app shows;
/// every change after that is written in the background, one row at a time,
/// instead of rewriting the whole list.
nonisolated final class TopiStore: @unchecked Sendable {
    static let shared = TopiStore()

    /// Most watched videos kept in History.
    static let historyLimit = 200
    /// Most videos whose progress is kept; the oldest go first.
    static let progressLimit = 5000

    private let container: NSPersistentContainer
    /// One background context for every write, so they apply in order.
    private let writer: NSManagedObjectContext

    private enum Entity {
        static let watchedVideo = "WatchedVideo"
        static let playbackProgress = "PlaybackProgress"
    }

    private enum LegacyKeys {
        static let history = "topi.watchHistory.v1"
        static let progress = "topi.playbackProgress.v1"
        static let fractions = "topi.playbackFraction.v1"
    }

    private init() {
        container = NSPersistentContainer(name: "Topi", managedObjectModel: Self.model)
        var loadError: Error?
        container.loadPersistentStores { _, error in
            loadError = error
        }
        if let loadError {
            // Keep the app working for this launch; nothing is saved.
            TopiLog.library.error("Core Data store failed to load: \(loadError.localizedDescription, privacy: .public)")
            let memory = NSPersistentStoreDescription()
            memory.type = NSInMemoryStoreType
            container.persistentStoreDescriptions = [memory]
            container.loadPersistentStores { _, _ in }
        }
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        writer = container.newBackgroundContext()
        writer.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }

    // MARK: - Watch history

    /// Newest first. Brings over history saved before Core Data, once.
    func loadHistory() -> [YouTubeVideo] {
        migrateLegacyHistory()
        let context = container.viewContext
        return context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: Entity.watchedVideo)
            request.sortDescriptors = [NSSortDescriptor(key: "watchedAt", ascending: false)]
            request.fetchLimit = Self.historyLimit
            let decoder = JSONDecoder()
            let rows = (try? context.fetch(request)) ?? []
            return rows.compactMap { row in
                (row.value(forKey: "payload") as? Data).flatMap { try? decoder.decode(YouTubeVideo.self, from: $0) }
            }
        }
    }

    /// Puts `video` at the top of History, dropping the oldest past the limit.
    func recordWatch(_ video: YouTubeVideo) {
        guard let payload = try? JSONEncoder().encode(video) else { return }
        write { context in
            let row = Self.row(for: video.videoId, entity: Entity.watchedVideo, in: context)
            row.setValue(Date(), forKey: "watchedAt")
            row.setValue(payload, forKey: "payload")
            try context.save()
            Self.trim(Entity.watchedVideo, sortedBy: "watchedAt", keeping: Self.historyLimit, in: context)
        }
    }

    func clearHistory() {
        write { context in
            Self.deleteAll(Entity.watchedVideo, in: context)
        }
    }

    // MARK: - Playback progress

    /// Where videos were left off, and how much of each was watched. Brings
    /// over progress saved before Core Data, once.
    func loadProgress() -> (positions: [String: Double], fractions: [String: Double]) {
        migrateLegacyProgress()
        let context = container.viewContext
        let loaded = context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: Entity.playbackProgress)
            request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
            var positions: [String: Double] = [:]
            var fractions: [String: Double] = [:]
            let rows = (try? context.fetch(request)) ?? []
            for row in rows {
                guard let videoId = row.value(forKey: "videoId") as? String else { continue }
                if let position = row.value(forKey: "position") as? Double {
                    positions[videoId] = position
                }
                if let fraction = row.value(forKey: "fraction") as? Double {
                    fractions[videoId] = fraction
                }
            }
            return (positions, fractions, rows.count)
        }
        if loaded.2 > Self.progressLimit {
            write { context in
                Self.trim(Entity.playbackProgress, sortedBy: "updatedAt", keeping: Self.progressLimit, in: context)
            }
        }
        return (loaded.0, loaded.1)
    }

    /// Saves one video's progress. A nil position means it starts over next
    /// time; a nil fraction leaves no red bar.
    func saveProgress(videoId: String, position: Double?, fraction: Double?) {
        write { context in
            let row = Self.row(for: videoId, entity: Entity.playbackProgress, in: context)
            row.setValue(position, forKey: "position")
            row.setValue(fraction, forKey: "fraction")
            row.setValue(Date(), forKey: "updatedAt")
            try context.save()
        }
    }

    func removeProgress(videoId: String) {
        write { context in
            let request = NSFetchRequest<NSManagedObject>(entityName: Entity.playbackProgress)
            request.predicate = NSPredicate(format: "videoId == %@", videoId)
            for row in try context.fetch(request) {
                context.delete(row)
            }
            try context.save()
        }
    }

    func clearProgress() {
        write { context in
            Self.deleteAll(Entity.playbackProgress, in: context)
        }
    }

    // MARK: - Writing

    private func write(_ work: @escaping @Sendable (NSManagedObjectContext) throws -> Void) {
        let writer = writer
        writer.perform {
            do {
                try work(writer)
            } catch {
                writer.rollback()
                TopiLog.library.error("Core Data write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The row for a video, made if there isn't one yet.
    private static func row(for videoId: String, entity: String, in context: NSManagedObjectContext) -> NSManagedObject {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = NSPredicate(format: "videoId == %@", videoId)
        request.fetchLimit = 1
        if let existing = try? context.fetch(request).first {
            return existing
        }
        let row = NSEntityDescription.insertNewObject(forEntityName: entity, into: context)
        row.setValue(videoId, forKey: "videoId")
        return row
    }

    /// Deletes the oldest rows past `limit`.
    private static func trim(_ entity: String, sortedBy key: String, keeping limit: Int, in context: NSManagedObjectContext) {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.sortDescriptors = [NSSortDescriptor(key: key, ascending: false)]
        request.fetchOffset = limit
        guard let extra = try? context.fetch(request), !extra.isEmpty else { return }
        extra.forEach(context.delete)
        try? context.save()
    }

    private static func deleteAll(_ entity: String, in context: NSManagedObjectContext) {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        for row in (try? context.fetch(request)) ?? [] {
            context.delete(row)
        }
        try? context.save()
    }

    // MARK: - Moving over from UserDefaults

    private func migrateLegacyHistory() {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: LegacyKeys.history) else { return }
        let videos = (try? JSONDecoder().decode([YouTubeVideo].self, from: data)) ?? []
        let encoder = JSONEncoder()
        let saved = writer.performAndWait {
            // Newest first in the old list: count back from now to keep the order.
            let now = Date()
            for (index, video) in videos.prefix(Self.historyLimit).enumerated() {
                guard let payload = try? encoder.encode(video) else { continue }
                let row = Self.row(for: video.videoId, entity: Entity.watchedVideo, in: writer)
                row.setValue(now.addingTimeInterval(-Double(index)), forKey: "watchedAt")
                row.setValue(payload, forKey: "payload")
            }
            return (try? writer.save()) != nil
        }
        if saved {
            defaults.removeObject(forKey: LegacyKeys.history)
        }
    }

    private func migrateLegacyProgress() {
        let defaults = UserDefaults.standard
        let positions = defaults.dictionary(forKey: LegacyKeys.progress)?.compactMapValues { $0 as? Double }
        let fractions = defaults.dictionary(forKey: LegacyKeys.fractions)?.compactMapValues { $0 as? Double }
        guard positions != nil || fractions != nil else { return }
        let saved = writer.performAndWait {
            let now = Date()
            let ids = Set((positions ?? [:]).keys).union((fractions ?? [:]).keys)
            for videoId in ids {
                let row = Self.row(for: videoId, entity: Entity.playbackProgress, in: writer)
                row.setValue(positions?[videoId], forKey: "position")
                row.setValue(fractions?[videoId], forKey: "fraction")
                row.setValue(now, forKey: "updatedAt")
            }
            return (try? writer.save()) != nil
        }
        if saved {
            defaults.removeObject(forKey: LegacyKeys.progress)
            defaults.removeObject(forKey: LegacyKeys.fractions)
        }
    }

    // MARK: - Model

    /// Built in code rather than an .xcdatamodeld, and made once: Core Data
    /// wants a single model instance per process.
    private static let model: NSManagedObjectModel = {
        func attribute(_ name: String, _ type: NSAttributeType, optional: Bool = false) -> NSAttributeDescription {
            let attribute = NSAttributeDescription()
            attribute.name = name
            attribute.attributeType = type
            attribute.isOptional = optional
            return attribute
        }

        func index(_ name: String, on attribute: NSAttributeDescription) -> NSFetchIndexDescription {
            NSFetchIndexDescription(name: name, elements: [NSFetchIndexElementDescription(property: attribute, collationType: .binary)])
        }

        let watched = NSEntityDescription()
        watched.name = Entity.watchedVideo
        watched.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        let watchedId = attribute("videoId", .stringAttributeType)
        let watchedAt = attribute("watchedAt", .dateAttributeType)
        watched.properties = [watchedId, watchedAt, attribute("payload", .binaryDataAttributeType)]
        watched.uniquenessConstraints = [["videoId"]]
        watched.indexes = [
            index("byVideoId", on: watchedId),
            index("byWatchedAt", on: watchedAt)
        ]

        let progress = NSEntityDescription()
        progress.name = Entity.playbackProgress
        progress.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        let progressId = attribute("videoId", .stringAttributeType)
        let updatedAt = attribute("updatedAt", .dateAttributeType)
        progress.properties = [
            progressId,
            attribute("position", .doubleAttributeType, optional: true),
            attribute("fraction", .doubleAttributeType, optional: true),
            updatedAt
        ]
        progress.uniquenessConstraints = [["videoId"]]
        progress.indexes = [
            index("byVideoId", on: progressId),
            index("byUpdatedAt", on: updatedAt)
        ]

        let model = NSManagedObjectModel()
        model.entities = [watched, progress]
        return model
    }()
}
