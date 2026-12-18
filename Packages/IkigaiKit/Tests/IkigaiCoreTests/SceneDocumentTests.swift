import Foundation
import Testing
@testable import IkigaiCore

struct SceneDocumentTests {
    let sandbox = FileManager.default.temporaryDirectory.appending(path: "ikigai-scene-\(UUID().uuidString)")
    var library: WallpaperLibrary { WallpaperLibrary(root: sandbox.appending(path: "Library"), importLimit: 1_000_000) }

    func sceneFolder(_ json: String, files: [String] = ["sky.png", "trees.png", "trees-mask.png"]) throws -> URL {
        let folder = sandbox.appending(path: "src/Dusk Lake")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in files { try Data([0]).write(to: folder.appending(path: name)) }
        try Data(json.utf8).write(to: folder.appending(path: "scene.json"))
        return folder
    }

    @Test func sceneFolderImportsAndResolves() throws {
        let folder = try sceneFolder("""
            {"version": 1, "particles": 9000, "layers": [
              {"image": "sky.png"},
              {"image": "trees.png", "depth": 4, "effect": "sway", "mask": "trees-mask.png"}]}
            """)
        let scene = try library.importSceneFolder(at: folder)
        #expect(scene.manifest.kind == .scene)
        let resolved = try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL)
        #expect(resolved.layers.count == 2)
        #expect(resolved.layers[0].effect == .none && resolved.layers[0].depth == 0)
        #expect(resolved.layers[1].depth == 1)  // clamped
        #expect(resolved.layers[1].mask?.lastPathComponent == "trees-mask.png")
        #expect(resolved.particles == SceneDocument.maxParticles)  // clamped
        #expect(library.load().wallpapers.map(\.id) == [scene.id])
    }

    @Test func version2ReadsNewFieldsAndClampsThem() throws {
        let folder = try sceneFolder("""
            {"version": 2, "particles": 300, "particleStyle": "embers",
             "grade": {"brightness": 1.1, "contrast": 9, "saturation": -1},
             "layers": [{"image": "sky.png", "effect": "scroll", "blur": 0.4, "glow": 3}]}
            """)
        let scene = try library.importSceneFolder(at: folder)
        let resolved = try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL)
        #expect(resolved.particleStyle == .embers)
        #expect(resolved.layers[0].effect == .scroll)
        #expect(resolved.layers[0].blur == 0.4)
        #expect(resolved.layers[0].glow == 1)
        #expect(resolved.grade == SceneDocument.Grade(brightness: 1.1, contrast: 2, saturation: 0))
    }

    @Test func version3ReadsPlacementAndClampsIt() throws {
        let folder = try sceneFolder(#"{"version": 3, "layers": [{"image": "sky.png", "x": 0.25, "y": -7, "scale": 99}, {"image": "trees.png"}]}"#)
        let scene = try library.importSceneFolder(at: folder)
        let layers = try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL).layers
        #expect(layers[0].x == 0.25)
        #expect(layers[0].y == -1)
        #expect(layers[0].scale == SceneDocument.scaleRange.upperBound)
        #expect(layers[1].x == 0 && layers[1].y == 0 && layers[1].scale == 1)  // absent: where it was made
    }

    @Test func version4ReadsPointerEffectsAndOlderFilesHaveNone() throws {
        let folder = try sceneFolder(#"{"version": 4, "pointer": {"light": 7, "ripples": true}, "layers": [{"image": "sky.png"}]}"#)
        let scene = try library.importSceneFolder(at: folder)
        #expect(try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL).pointer == .init(light: 1, ripples: true))
        let older = try library.importSceneFolder(at: try sceneFolder(#"{"version": 3, "layers": [{"image": "sky.png"}]}"#))
        #expect(try SceneDocument.load(entry: older.entryURL, package: older.packageURL).pointer == .off)
    }

    @Test func version5ReadsDayAndNightLayersAndClampsTheNightMood() throws {
        let folder = try sceneFolder(#"""
            {"version": 5, "night": {"brightness": 3, "saturation": 0.4},
             "layers": [{"image": "sky.png", "shows": "day"}, {"image": "trees.png", "shows": "night"}]}
            """#)
        let scene = try library.importSceneFolder(at: folder)
        let resolved = try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL)
        #expect(resolved.layers.map(\.shows) == [.day, .night])
        #expect(resolved.night == .init(brightness: 1, saturation: 0.4))  // night only darkens
        let older = try library.importSceneFolder(at: try sceneFolder(#"{"version": 4, "layers": [{"image": "sky.png"}]}"#))
        let old = try SceneDocument.load(entry: older.entryURL, package: older.packageURL)
        #expect(old.layers[0].shows == .always && old.night == .neutral)
    }

    @Test func version6ReadsMusicAndOlderScenesNeverListen() throws {
        let scene = try library.importSceneFolder(at: try sceneFolder(#"{"version": 6, "music": 4, "layers": [{"image": "sky.png"}]}"#))
        #expect(try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL).music == 1)
        let older = try library.importSceneFolder(at: try sceneFolder(#"{"version": 5, "layers": [{"image": "sky.png"}]}"#))
        #expect(try SceneDocument.load(entry: older.entryURL, package: older.packageURL).music == 0)
    }

    @Test func daylightFollowsTheClock() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func at(_ hour: Int, _ minute: Int = 0) throws -> Double {
            SceneDocument.daylight(at: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: hour, minute: minute))),
                                   calendar: calendar)
        }
        #expect(try at(3) == 0)
        #expect(try at(12) == 1)
        #expect(try at(22) == 0)
        #expect(abs(try at(6, 45) - 0.5) < 1e-9)   // halfway through dawn
        #expect(abs(try at(18, 45) - 0.5) < 1e-9)  // halfway through dusk
        #expect(try at(6, 30) < at(7))             // brightening, never jumping
        #expect(SceneDocument.Shows.night.visibility(daylight: 0.25) == 0.75)
    }

    @Test func aDaySkyUnderANightSkyCrossFadesWithoutDippingToBlack() {
        // Mid-dusk the night sky is half in. The day sky under it stays solid, so the mix is half and half.
        #expect(SceneDocument.Shows.opacities([.day, .night, .day, .always], daylight: 0.5) == [1, 0.5, 0.5, 1])
        // With no replacement above it, a day-only bottom layer still fades.
        #expect(SceneDocument.Shows.opacities([.day, .always], daylight: 0.25) == [0.25, 1])
    }

    @Test func placementMatchesTheRenderer() {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        #expect(SceneDocument.Layer.placed(whole, x: 0, y: 0, scale: 1, depth: 0) == whole)
        // Half size, nudged right: centred on 0.5 + 0.1.
        let half = SceneDocument.Layer.placed(whole, x: 0.1, y: 0, scale: 0.5, depth: 0)
        #expect(abs(half.midX - 0.6) < 1e-9 && abs(half.width - 0.5) < 1e-9)
        // Picking inverts placement: the corner of the half-size layer is the corner of its picture.
        let corner = SceneDocument.Layer.picturePoint(at: CGPoint(x: half.minX, y: half.minY), x: 0.1, y: 0, scale: 0.5, depth: 0)
        #expect(abs(corner.x) < 1e-9 && abs(corner.y) < 1e-9)
        // Depth adds a little overscan so parallax never shows an edge.
        #expect(SceneDocument.Layer.placed(whole, x: 0, y: 0, scale: 1, depth: 1).width > 1)
    }

    @Test func version1FilesReadWithDefaults() throws {
        let folder = try sceneFolder(#"{"version": 1, "layers": [{"image": "sky.png"}]}"#)
        let scene = try library.importSceneFolder(at: folder)
        let resolved = try SceneDocument.load(entry: scene.entryURL, package: scene.packageURL)
        #expect(resolved.particleStyle == .snow)
        #expect(resolved.grade == .neutral)
        #expect(resolved.layers[0].blur == 0 && resolved.layers[0].glow == 0)
    }

    @Test func layerOutsideThePackageIsRefused() throws {
        let folder = try sceneFolder(#"{"version": 1, "layers": [{"image": "../../../../etc/hosts"}]}"#)
        #expect(throws: WallpaperLibrary.ImportError.invalidPackage) { try library.importSceneFolder(at: folder) }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: library.root.path)) ?? []).isEmpty)
    }

    @Test func missingImageNewerVersionAndEmptyScenesAreRefused() throws {
        let entry = try sceneFolder(#"{"version": 1, "layers": [{"image": "nope.png"}]}"#).appending(path: "scene.json")
        let package = entry.deletingLastPathComponent()
        #expect(throws: SceneDocument.Failure.missingFile("nope.png")) { try SceneDocument.load(entry: entry, package: package) }

        // A newer file may use effects this build doesn't know; it must say "newer", not "unreadable".
        try Data(#"{"version": 99, "layers": [{"image": "sky.png", "effect": "warp-drive"}]}"#.utf8).write(to: entry)
        #expect(throws: SceneDocument.Failure.newerVersion(found: 99, supported: SceneDocument.currentVersion)) { try SceneDocument.load(entry: entry, package: package) }

        try Data(#"{"version": 1, "layers": []}"#.utf8).write(to: entry)
        #expect(throws: SceneDocument.Failure.noLayers) { try SceneDocument.load(entry: entry, package: package) }

        try Data("not json".utf8).write(to: entry)
        #expect(throws: SceneDocument.Failure.unreadable) { try SceneDocument.load(entry: entry, package: package) }
    }
}
