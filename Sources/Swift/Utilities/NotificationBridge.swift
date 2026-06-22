//
//  NotificationBridge.swift
//  Hermes
//
//  Bridges Objective-C NSNotifications to Combine publishers
//  All publishers dispatch to main thread since Obj-C posts from background threads
//

import Foundation
import Combine

extension NotificationCenter {
    var pandoraAuthenticatedPublisher: AnyPublisher<Void, Never> {
        publisher(for: .pandoraDidAuthenticate)
            .receive(on: DispatchQueue.main)
            .map { _ in () }
            .eraseToAnyPublisher()
    }
    
    var pandoraStationsLoadedPublisher: AnyPublisher<Void, Never> {
        publisher(for: .pandoraDidLoadStations)
            .receive(on: DispatchQueue.main)
            .map { _ in () }
            .eraseToAnyPublisher()
    }
    
    var songPlayingPublisher: AnyPublisher<Song, Never> {
        publisher(for: .stationDidPlaySong)
            .receive(on: DispatchQueue.main)
            .compactMap { notification -> Song? in
                // The notification object is the Station
                guard let station = notification.object as? Station else {
                    return nil
                }
                return station.playingSong
            }
            // Deduplicate by token (unique song ID) instead of title/artist
            // This allows the same song to be tracked if it plays again
            .removeDuplicates { $0.token == $1.token }
            .eraseToAnyPublisher()
    }
    
    var playbackStatePublisher: AnyPublisher<Bool, Never> {
        publisher(for: .audioStatusChanged)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .receive(on: DispatchQueue.main)
            .compactMap { notification -> Bool? in
                // The notification object is the AudioStreamer
                guard let streamer = notification.object as? AudioStreamer else {
                    return nil
                }
                return streamer.isPlaying
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    
    var pandoraErrorPublisher: AnyPublisher<String, Never> {
        publisher(for: .pandoraDidError)
            .receive(on: DispatchQueue.main)
            .compactMap { $0.hermesErrorMessage }
            .eraseToAnyPublisher()
    }
}

extension Notification {
    /// Extracts the most useful error message from a Hermes notification payload.
    ///
    /// Supports string payloads from Pandora.m as well as bridged `Error` / `NSError`
    /// values from Swift code and test doubles.
    var hermesErrorMessage: String? {
        if let message = userInfo?["err"] as? String, !message.isEmpty {
            return message
        }

        if let message = userInfo?["error"] as? String, !message.isEmpty {
            return message
        }

        if let error = userInfo?["err"] as? NSError {
            return error.localizedDescription
        }

        if let error = userInfo?["error"] as? NSError {
            return error.localizedDescription
        }

        if let error = userInfo?["err"] as? Error {
            return error.localizedDescription
        }

        if let error = userInfo?["error"] as? Error {
            return error.localizedDescription
        }

        return nil
    }
}
