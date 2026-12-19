import Foundation
import Security

enum TranscriptionKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.voicehidbridge.dualkeyvoice.openai",
         kSecAttrAccount as String: "transcriptions"]
    }

    static func validated(_ input: String) throws -> String {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw WireError.message("请在「设置 → 通用」填写有效的 OpenAI API Key。")
        }
        return key
    }

    static func load() throws -> String {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw WireError.message("无法读取钥匙串，可手动填写 API Key。") }
        return key
    }

    static func save(_ input: String) throws {
        let data = Data(try validated(input).utf8)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw WireError.message("无法保存到钥匙串。") }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WireError.message("无法删除钥匙串中的 API Key。")
        }
    }
}

enum OpenAITranscription {
    private struct Transcript: Decodable { let text: String }

    static func request(audio: Data, settings: VoiceSettings) throws -> URLRequest {
        let key = try TranscriptionKey.validated(settings.openAIKey)
        let boundary = "DualKey-\(UUID())"
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func append(_ string: String) { body.append(contentsOf: string.utf8) }
        func field(_ name: String, _ value: String) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model", "gpt-transcribe")
        for keyword in settings.openAIKeywords { field("keywords[]", keyword) }
        field("languages[]", settings.language.rawValue)
        if settings.language == .chinese { field("languages[]", "en") }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"capture.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(audio)
        append("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        return request
    }

    static func decode(_ data: Data, status: Int) throws -> String {
        switch status {
        case 200...299: break
        case 401: throw WireError.message("OpenAI API Key 无效，请检查密钥。")
        case 403, 404: throw WireError.message("请检查 OpenAI 项目是否可用 gpt-transcribe。")
        case 429: throw WireError.message("OpenAI 请求过多或额度不足，请检查用量。")
        default: throw WireError.message("OpenAI 转写失败（HTTP \(status)）。")
        }
        guard let response = try? JSONDecoder().decode(Transcript.self, from: data) else {
            throw WireError.message("无法读取 OpenAI 转写结果。")
        }
        let text = Speech.normalizeTranscript(response.text)
        guard !text.isEmpty else { throw WireError.message("OpenAI 没有识别到语音。") }
        return text
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // Speech.recognize runs on the inference queue, never on the main thread.
    private final class Reply: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var result: Result<String, Error>?
    }

    static func recognize(_ file: URL, settings: VoiceSettings, cancellation: SpeechCancellation?) throws -> String {
        let request = try request(audio: Data(contentsOf: file), settings: settings)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 75
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let reply = Reply()
        let task = session.dataTask(with: request) { data, response, error in
            reply.result = Result {
                guard error == nil, let http = response as? HTTPURLResponse else {
                    throw WireError.message("OpenAI 连接失败或超时，请检查网络。")
                }
                return try decode(data ?? Data(), status: http.statusCode)
            }
            reply.ready.signal()
        }
        cancellation?.install { task.cancel() }
        defer { cancellation?.clear() }
        try cancellation?.check()
        task.resume()
        guard reply.ready.wait(timeout: .now() + 80) == .success, let result = reply.result else {
            throw WireError.message("OpenAI 转写超时。")
        }
        try cancellation?.check()
        return try result.get()
    }
}
