import Foundation
import UniformTypeIdentifiers

actor DocmostAPIClient {
    nonisolated static let maximumResponseBytes = DocmostResponseSizeLimit.maximumBytes
    nonisolated static let maximumExportResponseBytes = DocmostResponseSizeLimit.maximumExportBytes

    nonisolated let baseURL: URL
    private let loader: any HTTPDataLoading
    private let decoder: JSONDecoder
    private let cookieJar: SessionCookieJar?

    init(
        baseURL: URL,
        loader: any HTTPDataLoading = DocmostURLSessionFactory.makeAPIURLSession(),
        decoder: JSONDecoder = DocmostJSONDecoder.make(),
        cookieJar: SessionCookieJar? = nil
    ) {
        self.baseURL = baseURL
        self.loader = loader
        self.decoder = decoder
        self.cookieJar = cookieJar
    }

    /// A client for the same server that sends only `cookies` and leaves the shared cookie jar alone.
    nonisolated func using(cookies: [StoredHTTPCookie]) -> DocmostAPIClient {
        DocmostAPIClient(baseURL: baseURL, loader: loader, cookieJar: SessionCookieJar(cookies: cookies))
    }

    func send<T: Decodable & Sendable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let (data, _) = try await response(to: endpoint.urlRequest(baseURL: baseURL)) { [loader] in
            try await loader.data(for: $0)
        }

        do {
            let envelope = try DocmostJSONDecoder.decode(APIEnvelope<T>.self, from: data, using: decoder)
            return envelope.data
        } catch {
            throw APIError.decodingFailed(error.localizedDescription)
        }
    }

    func sendVoid(_ endpoint: Endpoint) async throws {
        _ = try await response(to: endpoint.urlRequest(baseURL: baseURL)) { [loader] in
            try await loader.data(for: $0)
        }
    }

    func loadImageData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = DocmostRequestTimeout.standard
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        return try await response(to: request) { [loader] in
            try await loader.data(for: $0)
        }.data
    }

    func uploadFile(fileURL: URL, pageId: String, attachmentId: String? = nil) async throws -> DocmostAttachment {
        let mimeType = Self.mimeType(for: fileURL)
        let fileName = fileURL.lastPathComponent.isEmpty ? "file" : fileURL.lastPathComponent
        var fields = [MultipartFormDataField(name: "pageId", value: pageId)]
        if let attachmentId {
            fields.append(MultipartFormDataField(name: "attachmentId", value: attachmentId))
        }

        let multipartBody = try MultipartFormDataWriter.writeBody(
            fields: fields,
            file: MultipartFormDataFile(
                fieldName: "file",
                fileURL: fileURL,
                fileName: fileName,
                mimeType: mimeType
            )
        )
        defer {
            try? FileManager.default.removeItem(at: multipartBody.fileURL)
        }

        var request = URLRequest(url: uploadFileURL)
        request.httpMethod = "POST"
        request.timeoutInterval = DocmostRequestTimeout.transfer
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "multipart/form-data; boundary=\(multipartBody.boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue(multipartBody.contentLength.description, forHTTPHeaderField: "Content-Length")

        let (data, _) = try await response(to: request) { [loader] in
            try await loader.upload(for: $0, fromFile: multipartBody.fileURL)
        }
        return try decodeUploadResponse(from: data)
    }

    func exportPage(
        pageId: String,
        format: DocmostPageExportFormat,
        includeChildren: Bool = false,
        includeAttachments: Bool = false
    ) async throws -> DocmostPageExportFile {
        let request = try Endpoint.exportPage(
            pageId: pageId,
            format: format,
            includeChildren: includeChildren,
            includeAttachments: includeAttachments
        ).urlRequest(baseURL: baseURL)
        let maximumBytes = Self.maximumExportResponseBytes
        let (data, httpResponse) = try await response(to: request, maximumBytes: maximumBytes) { [loader] in
            try await loader.data(for: $0, maximumBytes: maximumBytes)
        }
        return DocmostPageExportFile(
            data: data,
            fileName: Self.exportFileName(
                from: httpResponse.value(forHTTPHeaderField: "Content-Disposition"),
                fallbackExtension: format.defaultFilenameExtension
            ),
            mimeType: httpResponse.value(forHTTPHeaderField: "Content-Type")
        )
    }

    func importPage(fileURL: URL, spaceId: String) async throws -> DocmostPage {
        let mimeType = Self.mimeType(for: fileURL)
        let fileName = fileURL.lastPathComponent.isEmpty ? "import" : fileURL.lastPathComponent
        let multipartBody = try MultipartFormDataWriter.writeBody(
            fields: [MultipartFormDataField(name: "spaceId", value: spaceId)],
            file: MultipartFormDataFile(
                fieldName: "file",
                fileURL: fileURL,
                fileName: fileName,
                mimeType: mimeType
            )
        )
        defer {
            try? FileManager.default.removeItem(at: multipartBody.fileURL)
        }

        var request = URLRequest(url: importPageURL)
        request.httpMethod = "POST"
        request.timeoutInterval = DocmostRequestTimeout.transfer
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "multipart/form-data; boundary=\(multipartBody.boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue(multipartBody.contentLength.description, forHTTPHeaderField: "Content-Length")

        let (data, _) = try await response(to: request) { [loader] in
            try await loader.upload(for: $0, fromFile: multipartBody.fileURL)
        }
        return try decodeImportResponse(from: data)
    }

    /// Runs `load` with the session's cookies attached and returns its response if the server accepted it.
    private func response(
        to request: URLRequest,
        maximumBytes: Int = DocmostAPIClient.maximumResponseBytes,
        load: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = request
        request.httpShouldHandleCookies = false
        let cookieGeneration = await cookieJar?.generation
        if let url = request.url, let cookieHeader = await cookieJar?.cookieHeader(for: url) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await load(request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        if let url = request.url {
            await cookieJar?.ingestCookies(from: httpResponse, requestURL: url, generation: cookieGeneration)
        }
        guard data.count <= maximumBytes else {
            throw APIError.responseTooLarge
        }
        guard 200..<300 ~= httpResponse.statusCode else {
            throw APIError.httpStatus(httpResponse.statusCode, decodeErrorMessage(from: data))
        }
        return (data, httpResponse)
    }

    private func decodeErrorMessage(from data: Data) -> String? {
        guard data.isEmpty == false else { return nil }
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = object["message"] as? String
        else {
            return nil
        }
        return message
    }

    private var uploadFileURL: URL {
        baseURL
            .appending(path: AppConfig.apiPathPrefix)
            .appending(path: "files/upload")
    }

    private var importPageURL: URL {
        baseURL
            .appending(path: AppConfig.apiPathPrefix)
            .appending(path: "pages/import")
    }

    private func decodeUploadResponse(from data: Data) throws -> DocmostAttachment {
        do {
            return try DocmostJSONDecoder.decode(DocmostAttachment.self, from: data, using: decoder)
        } catch {
            do {
                return try DocmostJSONDecoder.decode(
                    APIEnvelope<DocmostAttachment>.self,
                    from: data,
                    using: decoder
                ).data
            } catch {
                throw APIError.decodingFailed(error.localizedDescription)
            }
        }
    }

    private func decodeImportResponse(from data: Data) throws -> DocmostPage {
        do {
            return try DocmostJSONDecoder.decode(APIEnvelope<DocmostPage>.self, from: data, using: decoder).data
        } catch {
            do {
                return try DocmostJSONDecoder.decode(DocmostPage.self, from: data, using: decoder)
            } catch {
                throw APIError.decodingFailed(error.localizedDescription)
            }
        }
    }

    private static func mimeType(for fileURL: URL) -> String {
        let pathExtension = fileURL.pathExtension
        guard pathExtension.isEmpty == false else {
            return "application/octet-stream"
        }

        return UTType(filenameExtension: pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    private static func exportFileName(from contentDisposition: String?, fallbackExtension: String) -> String {
        guard let contentDisposition else {
            return "docmost-page.\(fallbackExtension)"
        }

        let fields = contentDisposition
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        if let encodedName = fields.compactMap({ field -> String? in
            guard field.lowercased().hasPrefix("filename*=") else { return nil }
            let value = field.dropFirst("filename*=".count)
            let components = String(value).split(separator: "'", omittingEmptySubsequences: false)
            guard components.count >= 3 else {
                return String(value)
            }
            return components.dropFirst(2).joined(separator: "'")
        }).first {
            return encodedName.removingPercentEncoding ?? encodedName
        }

        if let fileName = fields.compactMap({ field -> String? in
            guard field.lowercased().hasPrefix("filename=") else { return nil }
            return String(field.dropFirst("filename=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }).first {
            return fileName.removingPercentEncoding ?? fileName
        }

        return "docmost-page.\(fallbackExtension)"
    }
}
