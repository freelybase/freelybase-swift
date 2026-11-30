import Foundation

/// 已上传文件。`path` 为服务端相对路径，`url` 为可访问地址。
public final class FreelyFile: NSObject {
    public let path: String

    init(_ path: String) {
        self.path = path
        super.init()
    }

    public var url: String {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
        return "\(HttpClient.trimSlash(Freelybase.shared.baseUrl))\(path)"
    }

    public var name: String {
        path.split(separator: "/").last.map(String.init) ?? ""
    }

    public override var description: String { path }

    public static func fromPath(_ path: String) -> FreelyFile {
        FreelyFile(path)
    }

    public static func fromUrl(_ url: String) -> FreelyFile {
        let base = HttpClient.trimSlash(Freelybase.shared.baseUrl)
        if url.hasPrefix(base) {
            return FreelyFile(String(url.dropFirst(base.count)))
        }
        return FreelyFile(url)
    }

    public static func upload(fileUrl: URL, mimeType: String? = nil) -> FreelyCall<FreelyFile> {
        freelyCall {
            let data = try Data(contentsOf: fileUrl)
            let filename = fileUrl.lastPathComponent.isEmpty
                ? "upload_\(Int(Date().timeIntervalSince1970))"
                : fileUrl.lastPathComponent
            return try await uploadBytes(data, fileName: filename, mimeType: mimeType)
        }
    }

    public static func upload(path: String, mimeType: String? = nil) -> FreelyCall<FreelyFile> {
        upload(fileUrl: URL(fileURLWithPath: path), mimeType: mimeType)
    }

    public static func upload(data: Data, fileName: String, mimeType: String? = nil) -> FreelyCall<FreelyFile> {
        freelyCall {
            try await uploadBytes(data, fileName: fileName, mimeType: mimeType)
        }
    }

    public static func uploadAll(_ fileUrls: [URL], mimeType: String? = nil) -> FreelyCall<[FreelyFile]> {
        freelyCall {
            var files: [FreelyFile] = []
            for url in fileUrls {
                let data = try Data(contentsOf: url)
                let filename = url.lastPathComponent.isEmpty
                    ? "upload_\(Int(Date().timeIntervalSince1970))"
                    : url.lastPathComponent
                files.append(try await uploadBytes(data, fileName: filename, mimeType: mimeType))
            }
            return files
        }
    }

    public static func uploadAll(_ items: [(data: Data, fileName: String)], mimeType: String? = nil) -> FreelyCall<[FreelyFile]> {
        freelyCall {
            var files: [FreelyFile] = []
            for item in items {
                files.append(try await uploadBytes(item.data, fileName: item.fileName, mimeType: mimeType))
            }
            return files
        }
    }

    public static func guessMime(_ fileName: String) -> String {
        switch (fileName.split(separator: ".").last ?? "").lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        case "mp4": return "video/mp4"
        case "mp3": return "audio/mpeg"
        case "txt": return "text/plain"
        case "json": return "application/json"
        default: return "application/octet-stream"
        }
    }

    private static func uploadBytes(_ data: Data, fileName: String, mimeType: String?) async throws -> FreelyFile {
        let mime = mimeType ?? guessMime(fileName)
        let response = try await HttpClient.upload(data: data, filename: fileName, mimeType: mime)
        let path = FBValue.string(response["path"])
        guard !path.isEmpty else {
            throw FreelyException("文件上传响应缺少 path 字段", statusCode: FreelyException.FILE_UPLOAD_FAILED)
        }
        return FreelyFile(path)
    }
}

public extension String {
    func toFreelyFile() -> FreelyFile {
        FreelyFile.fromPath(self)
    }
}

public typealias FBFile = FreelyFile
