// ModuleResourceBundle.swift
// OCCTSwiftViewport
//
// Finds this module's resource bundle without SwiftPM's generated `Bundle.module` (#276).

import Foundation

/// Anchors `Bundle(for:)` in this module's image, as the generated accessor's `BundleFinder` does.
private final class ModuleBundleFinder {}

/// Finds the module's resource bundle, `OCCTSwiftViewport_OCCTSwiftViewport.bundle`, and returns
/// `nil` when it is not there.
///
/// SwiftPM generates `Bundle.module` for a target with resources, and that accessor ends in
/// `fatalError` when it finds no bundle. A host copied away from its build directory therefore
/// ended the process on its first renderer, and the `nil` the renderers' failable inits are meant
/// to return could not be reached. Nothing in this module touches `Bundle.module`: the renderers
/// look the bundle up here and treat a miss as "no shader library".
///
/// The search is the accessor's, in its order: in a debug build the directory named by
/// `PACKAGE_RESOURCE_BUNDLE_PATH` (or `PACKAGE_RESOURCE_BUNDLE_URL`), then the main bundle's
/// `resourceURL` (an app), the resource directory of the bundle holding this module (a
/// framework, or a test bundle under Xcode's build system), and the main bundle's `bundleURL` (a
/// command-line tool: the executable's own directory). Last comes the directory that holds the
/// module's own bundle when that is not the main bundle: SwiftPM's native build system puts the
/// resource bundle beside the `.xctest`, and its accessor reaches it there through an absolute
/// path to the build directory that was baked in at build time. This lookup has no such path, so
/// a host built that way and copied away needs the bundle beside it, as any other host does.
enum ModuleResourceBundle {

    /// The bundle's name, which SwiftPM builds as `<package>_<target>`, without `.bundle`.
    static let name = "OCCTSwiftViewport_OCCTSwiftViewport"

    /// The module's resource bundle, or `nil` when none of `searchDirectories()` holds it.
    ///
    /// Looked up on every call, not cached, so a host that installs the bundle after a first miss
    /// gets it on the next renderer.
    ///
    /// - Returns: The bundle, or `nil` when it is not installed.
    static func locate() -> Bundle? {
        locate(in: searchDirectories())
    }

    /// The first `<directory>/<name>.bundle` that opens as a bundle, or `nil`.
    ///
    /// - Parameters:
    ///   - directories: The directories to look in, in order; `nil` entries are skipped.
    ///   - name: The bundle's name without `.bundle`.
    /// - Returns: The bundle, or `nil` when no directory holds one of that name.
    static func locate(in directories: [URL?], name: String = Self.name) -> Bundle? {
        for directory in directories {
            if let bundle = directory.flatMap({
                Bundle(url: $0.appendingPathComponent(name + ".bundle"))
            }) {
                return bundle
            }
        }
        return nil
    }

    /// The paths `locate()` searches, in order and without repeats, for a log line.
    ///
    /// A command-line tool's resource directory and main bundle are the same directory.
    static func searchedPaths() -> [String] {
        var paths: [String] = []
        for path in searchDirectories().compactMap({ $0?.path }) where !paths.contains(path) {
            paths.append(path)
        }
        return paths
    }

    /// The directories that may hold the bundle, in the order of SwiftPM's accessor, then one more.
    ///
    /// - Parameters:
    ///   - environment: The process environment; only read in a debug build.
    ///   - main: The host's main bundle.
    ///   - own: The bundle that holds this module's code: the main bundle when the module is linked
    ///     into the host, the framework or test bundle otherwise.
    /// - Returns: The directories, `nil` where a bundle has no resource directory.
    static func searchDirectories(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        main: Bundle = .main,
        own: Bundle = Bundle(for: ModuleBundleFinder.self)
    ) -> [URL?] {
        var directories: [URL?] = []
        #if DEBUG
            // The accessor prefers the `_PATH` name; `_URL` is the older spelling it still reads.
            if let override = environment["PACKAGE_RESOURCE_BUNDLE_PATH"]
                ?? environment["PACKAGE_RESOURCE_BUNDLE_URL"]
            {
                directories.append(URL(fileURLWithPath: override, isDirectory: true))
            }
        #endif
        directories.append(main.resourceURL)
        directories.append(own.resourceURL)
        directories.append(main.bundleURL)
        if own.bundleURL != main.bundleURL {
            directories.append(own.bundleURL.deletingLastPathComponent())
        }
        return directories
    }
}
