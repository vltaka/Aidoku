//
//  ModelManager.swift
//  Aidoku
//
//  Created by Skitty on 6/25/25.
//

import CoreML

struct ModelList: Decodable {
    let models: [ModelInfo]
}

struct ModelInfo: Codable {
    var name: String?
    var info: String?
    var tags: [String]?
    var type: String?
    var miniOS: Int?
    var config: [String: JSONAnyValue]?
    var file: String
    var size: Int?
    var version: Int = 1

    init(file: String) {
        self.file = file
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        info = try container.decodeIfPresent(String.self, forKey: .info)
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        miniOS = try container.decodeIfPresent(Int.self, forKey: .miniOS)
        config = try container.decodeIfPresent([String: JSONAnyValue].self, forKey: .config)
        file = try container.decode(String.self, forKey: .file)
        size = try container.decodeIfPresent(Int.self, forKey: .size)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
    }
}

actor ModelManager {
    static let shared = ModelManager()

    static private let modelListUrl = URL(string: "http://upscale.aidoku.app/models.json")!
    static private let supportedModelTypes: Set<String> = ["multiarray", "image"]

    private var imageModelCache: [String: ImageProcessingModel] = [:]
    private var cachedModelList: ModelList?
    private var downloadRevisions: [String: UUID] = [:]

    // download a model from the server and save to local disk
    func downloadModel(_ model: ModelInfo) async throws {
        guard let url = URL(string: model.file, relativeTo: Self.modelListUrl),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw URLError(.badURL)
        }
        let fileName = (model.file as NSString).lastPathComponent
        guard fileName.hasSuffix(".mlpackage") || fileName.hasSuffix(".mlmodel") else {
            throw URLError(.unsupportedURL)
        }
        let modelsRoot = try modelsDirectory()
        let fileURL = modelsRoot.appendingPathComponent(fileName)
        let revision = UUID()
        downloadRevisions[fileName] = revision
        defer {
            if downloadRevisions[fileName] == revision { downloadRevisions[fileName] = nil }
        }

        let fm = FileManager.default
        let stagingDirectory = modelsRoot.appendingPathComponent(".download-\(revision.uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let stagedModel = stagingDirectory.appendingPathComponent(fileName)
        let previousModel = stagingDirectory.appendingPathComponent("previous")
        var preserveRecoveryCopy = false
        defer {
            if !preserveRecoveryCopy { try? fm.removeItem(at: stagingDirectory) }
        }

        var metadata = model
        metadata.file = fileName
        metadata.size = nil
        let metadataData = try JSONEncoder().encode(metadata)
        let isPackage = fileName.hasSuffix(".mlpackage")
        let (data, response) = try await URLSession.shared.data(from: isPackage ? url.appendingPathExtension("zip") : url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        guard downloadRevisions[fileName] == revision else { throw CancellationError() }

        if isPackage {
            let archiveURL = stagingDirectory.appendingPathComponent("model.zip")
            try data.write(to: archiveURL, options: .atomic)
            try fm.unzipItem(at: archiveURL, to: stagedModel)
        } else {
            try data.write(to: stagedModel, options: .atomic)
        }
        try Task.checkCancellation()

        // Install only after the download/extraction succeeds. Keep the old
        // model until both the model and its metadata have been saved.
        let hadPreviousModel = fm.fileExists(atPath: fileURL.path)
        if hadPreviousModel { try fm.moveItem(at: fileURL, to: previousModel) }
        var installedNewModel = false
        do {
            try fm.moveItem(at: stagedModel, to: fileURL)
            installedNewModel = true
            let metadataURL = try metadataURL(forModelFile: fileName)
            try metadataData.write(to: metadataURL, options: .atomic)
        } catch {
            do {
                if installedNewModel { try fm.removeItem(at: fileURL) }
                if hadPreviousModel { try fm.moveItem(at: previousModel, to: fileURL) }
            } catch {
                preserveRecoveryCopy = true
                LogManager.logger.error("Failed to restore previous model; recovery copy at \(previousModel.path): \(error)")
            }
            throw error
        }
        imageModelCache[fileName] = nil
    }

    // remove a downloaded model from disk
    func removeModel(withFile modelFile: String) {
        let fileName = (modelFile as NSString).lastPathComponent
        downloadRevisions[fileName] = nil
        guard let fileURL = try? modelsDirectory().appendingPathComponent(fileName) else { return }

        // remove model file
        try? FileManager.default.removeItem(at: fileURL)
        // remove metadata file
        if let metadataURL = try? metadataURL(forModelFile: fileName) {
            try? FileManager.default.removeItem(at: metadataURL)
        }
        // remove from cache
        imageModelCache[fileName] = nil
    }

    // get installed models from disk
    // fetches extra info from the server if available
    func getInstalledModels() async -> [ModelInfo] {
        guard
            let modelsDir = try? modelsDirectory(),
            let files = try? FileManager.default.contentsOfDirectory(atPath: modelsDir.path)
        else {
            return []
        }

        return files.compactMap { file in
            guard file.hasSuffix(".mlpackage") || file.hasSuffix(".mlmodel") else { return nil }  // only show models

            let filePath = (modelsDir.path as NSString).appendingPathComponent(file)

            // load model metadata
            let metadataPath = filePath + ".json"
            var info: ModelInfo?
            if
                let data = try? Data(contentsOf: URL(fileURLWithPath: metadataPath)),
                let meta = try? JSONDecoder().decode(ModelInfo.self, from: data)
            {
                info = meta
                info?.file = file  // ensure file field is just the local file name
            }
            if info == nil {
                info = ModelInfo(file: file)
            }

            var fileSize: Int?
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: filePath, isDirectory: &isDir) {
                if isDir.boolValue {
                    // if it's a directory (.mlpackage), sum all contained file sizes
                    if let enumerator = FileManager.default.enumerator(atPath: filePath) {
                        var total: Int = 0
                        for case let subpath as String in enumerator {
                            let subfilePath = (filePath as NSString).appendingPathComponent(subpath)
                            if
                                let attrs = try? FileManager.default.attributesOfItem(atPath: subfilePath),
                                let subfileSize = attrs[.size] as? NSNumber
                            {
                                total += subfileSize.intValue
                            }
                        }
                        fileSize = total
                    }
                } else {
                    // if it's a file, just get its size
                    if
                        let attrs = try? FileManager.default.attributesOfItem(atPath: filePath),
                        let singleFileSize = attrs[.size] as? NSNumber
                    {
                        fileSize = singleFileSize.intValue
                    }
                }
            } else {
                fileSize = nil
            }
            info?.size = fileSize

            return info
        }
    }

    // get new models and updates from the server
    func getAvailableModels() async -> [ModelInfo]? {
        guard
            let modelList = try? await fetchModelList()
        else {
            return nil
        }

        let installedVersions = Dictionary(
            (await getInstalledModels()).map { ($0.file, $0.version) },
            uniquingKeysWith: { first, _ in first }
        )

        return modelList.models.filter {
            if let miniOS = $0.miniOS, miniOS > ProcessInfo.processInfo.operatingSystemVersion.majorVersion {
                // filter out models not supported on current iOS version
                return false
            }
            if let type = $0.type {
                let fileName = ($0.file as NSString).lastPathComponent
                return Self.supportedModelTypes.contains(type)
                    && $0.version > (installedVersions[fileName] ?? 0)
            } else {
                return false
            }
        }
    }

    // set the currently enabled model
    nonisolated func setEnabledModel(fileName: String?) {
        UserDefaults.standard.set(fileName, forKey: "Data.enabledModelFile")
    }

    // get currently enabled model file name
    nonisolated func getEnabledModelFileName() -> String? {
        UserDefaults.standard.string(forKey: "Data.enabledModelFile")
    }

    // get an instance of the currently enabled model
    func getEnabledModel() throws -> ImageProcessingModel? {
        guard let fileName = getEnabledModelFileName() else {
            return nil
        }
        return try loadModel(info: .init(file: fileName))
    }
}

// MARK: - Helpers
extension ModelManager {
    // get the directory where models are stored
    private func modelsDirectory() throws -> URL {
        let modelsDir = FileManager.default.documentDirectory.appendingPathComponent("Models")
        if !FileManager.default.fileExists(atPath: modelsDir.path) {
            try FileManager.default.createDirectory(
                at: modelsDir,
                withIntermediateDirectories: true
            )
        }
        return modelsDir
    }

    // get the list of models from the server
    private func fetchModelList() async throws -> ModelList {
        if let cachedModelList {
            return cachedModelList
        }
        let modelList: ModelList = try await URLSession.shared.object(from: Self.modelListUrl)
        cachedModelList = modelList
        return modelList
    }

    // get the url to an installed model's metadata file
    private func metadataURL(forModelFile fileName: String) throws -> URL {
        try modelsDirectory().appendingPathComponent(fileName + ".json")
    }

    // load a usable instance of an image model from the disk
    private func loadModel(info: ModelInfo) throws -> ImageProcessingModel? {
        let modelsDir = try modelsDirectory()
        let fileName = (info.file as NSString).lastPathComponent
        let fileURL = modelsDir.appendingPathComponent(fileName)

        // return cached model if available
        if let cached = imageModelCache[fileName] {
            return cached
        }

        // get model type from given info, or try loading from metadata
        var info = info
        if info.type == nil {
            let metadataURL = try metadataURL(forModelFile: fileName)
            if
                let data = try? Data(contentsOf: metadataURL),
                let meta = try? JSONDecoder().decode(ModelInfo.self, from: data)
            {
                info = meta
            }
        }

        guard let modelType = info.type else { return nil }

        // load coreml model
        let compiledUrl = try MLModel.compileModel(at: fileURL)
        let mlModel = try MLModel(contentsOf: compiledUrl)
        let model: ImageProcessingModel?

        let config = info.config?.compactMapValues { $0.toRaw() } ?? [:]

        switch modelType.lowercased() {
            case "multiarray":
                model = MultiArrayModel(model: mlModel, config: config)
            case "image":
                model = ImageModel(model: mlModel, config: config)
            default:
                model = nil
        }
        if let model {
            imageModelCache[fileName] = model
        }
        return model
    }
}
