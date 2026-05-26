import Foundation
import Testing

@Suite("Repository guardrails")
struct RepositoryGuardTests {
    @Test func packageVendsOnlyFacadeLibraryAndExecutableProducts() throws {
        let root = repositoryRoot()
        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let productLines = manifest
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix(".library(") || $0.hasPrefix(".executable(") }

        #expect(productLines == [
            #".library(name: "ASACoreKit", targets: ["ASACore"]),"#,
            #".library(name: "ASARuntimeKit", targets: ["ASARuntime"]),"#,
            #".library(name: "ASAApplicationKit", targets: ["ASAApplication"]),"#,
            #".library(name: "ASALocalAdapters", targets: ["ASALocalAdapters"]),"#,
            #".library(name: "ASA", targets: ["ASA"]),"#,
            #".executable(name: "asa", targets: ["ASACommand"])"#
        ])
        #expect(manifest.contains(#".library(name: "ASACoreKit""#))
        #expect(manifest.contains(#".library(name: "ASARuntimeKit""#))
        #expect(manifest.contains(#".library(name: "ASAApplicationKit""#))
        #expect(manifest.contains(#".library(name: "ASALocalAdapters""#))
        #expect(!manifest.contains(#".library(name: "ASACore""#))
        #expect(!manifest.contains(#".library(name: "ASARuntime""#))
        #expect(!manifest.contains(#".library(name: "ASAApplication""#))
        #expect(!manifest.contains(#".library(name: "ASAAdapters""#))
        #expect(manifest.contains(#".target(name: "ASAApplication", dependencies: ["ASACore"]),"#))
        #expect(!manifest.contains(#".target(name: "ASAApplication", dependencies: ["ASACore", "ASARuntime"])"#))
    }

    @Test func canonicalParityDocExistsAndMarksGeneratedArtifacts() throws {
        let root = repositoryRoot()
        let path = root.appendingPathComponent("Docs/MINIGO_PARITY_BROWNFIELD_AND_IMPLEMENTATION_PLAN.md")
        let text = try String(contentsOf: path, encoding: .utf8)
        #expect(text.contains(".build"))
        #expect(text.contains("Verification/*"))
        #expect(text.contains("[FACT]"))
        #expect(text.contains("[UNKNOWN]"))
    }

    @Test func coreLayerDoesNotImportAdapterOrCommandModules() throws {
        let root = repositoryRoot()
        let coreFiles = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Sources/ASACore"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        for file in coreFiles {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("import ASAAdapters"), Comment(rawValue: file.lastPathComponent))
            #expect(!text.contains("import ASAApplication"), Comment(rawValue: file.lastPathComponent))
            #expect(!text.contains("import ASACommand"), Comment(rawValue: file.lastPathComponent))
        }
    }

    @Test func layerImportsStayCleanAcrossTargets() throws {
        let root = repositoryRoot()
        let files = try sourceFiles(root: root)
        for file in files {
            let relative = file.path.replacingOccurrences(of: root.path + "/", with: "")
            let imports = try importedModules(file)
            for module in imports {
                try assertImportAllowed(relativePath: relative, module: module)
            }
        }
    }

    @Test func repositoryContainsNoTrackedArchivesOrUnexpectedRootBinaries() throws {
        let root = repositoryRoot()
        let fm = FileManager.default

        let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                continue
            }
            switch url.pathExtension.lowercased() {
            case "zip", "tar", "gz", "tgz", "bz2", "xz":
                Issue.record("archive artifact should not be present: \(url.path)")
            default:
                break
            }
        }

        let rootFiles = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles])
        for file in rootFiles {
            if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                continue
            }
            let name = file.lastPathComponent
            if [".DS_Store", "Package.swift", "Package.resolved", "README.md"].contains(name) || name.hasSuffix(".md") {
                continue
            }
            switch file.pathExtension.lowercased() {
            case "", "swift", "json", "yaml", "yml", "txt", "log", "db", "err":
                break
            default:
                Issue.record("unexpected root file extension for \(name)")
            }
        }
    }

    @Test func generatedArtifactsStayInAllowedRoots() throws {
        let root = repositoryRoot()
        let allowedPrefixes = [
            root.appendingPathComponent(".build").path + "/",
            root.appendingPathComponent("Verification").path + "/"
        ]

        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            let path = url.path
            if path.contains("/.git/") {
                continue
            }
            let last = url.lastPathComponent
            if last == ".build" || last == "Verification" {
                continue
            }
            if path == root.appendingPathComponent(".DS_Store").path {
                continue
            }
            if last == ".DS_Store" || last == "build.db" || last.hasSuffix(".log") {
                let isAllowed = allowedPrefixes.contains { path.hasPrefix($0) }
                #expect(isAllowed, Comment(rawValue: path))
            }
        }
    }
}

private func repositoryRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func sourceFiles(root: URL) throws -> [URL] {
    let sources = root.appendingPathComponent("Sources")
    let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
    var files: [URL] = []
    while let url = enumerator?.nextObject() as? URL {
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            continue
        }
        if url.pathExtension == "swift" {
            files.append(url)
        }
    }
    return files.sorted { $0.path < $1.path }
}

private func importedModules(_ file: URL) throws -> [String] {
    try String(contentsOf: file, encoding: .utf8)
        .components(separatedBy: .newlines)
        .compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("import ") else { return nil }
            return trimmed.replacingOccurrences(of: "import ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
}

private func assertImportAllowed(relativePath: String, module: String) throws {
    func forbid(_ values: [String]) throws {
        if values.contains(module) {
            throw NSError(domain: "RepositoryGuard", code: 1, userInfo: [NSLocalizedDescriptionKey: "forbidden import \(module) in \(relativePath)"])
        }
    }

    if relativePath.hasPrefix("Sources/ASACore/") {
        try forbid(["ASAAdapters", "ASALocalAdapters", "ASAApplication", "ASACommand", "ASARuntime", "ASASoaCLIKit", "soaKit"])
        return
    }
    if relativePath.hasPrefix("Sources/ASARuntime/") {
        try forbid(["ASAAdapters", "ASALocalAdapters", "ASAApplication", "ASACommand", "ASASoaCLIKit", "soaKit"])
        return
    }
    if relativePath.hasPrefix("Sources/ASAApplication/") {
        try forbid(["ASAAdapters", "ASALocalAdapters", "ASACommand", "ASASoaCLIKit", "soaKit"])
        return
    }
    if relativePath.hasPrefix("Sources/ASALocalAdapters/") {
        try forbid(["ASAAdapters", "ASAApplication", "ASACommand", "ASARuntime", "ASASoaCLIKit", "soaKit"])
        return
    }
    if relativePath.hasPrefix("Sources/ASAAdapters/") {
        try forbid(["ASAApplication", "ASACommand", "ASARuntime", "ASASoaCLIKit"])
        return
    }
    if relativePath.hasPrefix("Sources/ASASoaCLIKit/") {
        try forbid(["ASACore", "ASARuntime", "ASAApplication", "ASAAdapters", "ASACommand"])
        return
    }
    if relativePath.hasPrefix("Sources/ASA/") {
        try forbid(["ASACommand", "ASASoaCLIKit"])
    }
}
