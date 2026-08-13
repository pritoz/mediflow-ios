import Foundation
import UIKit

struct APIConfig {
    // Simulator: http://127.0.0.1:8000
    // Real iPhone: http://YOUR_PC_IP:8000
    static var baseURL = "https://mediread-api.onrender.com/"
}

struct AnalysisResult: Codable, Equatable {
    var parsed_text: String
    var rich_translation: RichTranslation
    var risk_assessments: [RiskAssessment]
    var extracted_info: ExtractedInfo?
}

struct RichTranslation: Codable, Equatable {
    var summary: String
    var test_results: [TestResult]
    var medications: [Medication]
    var action_items: [String]
    var full_explanation: String
}

struct TestResult: Codable, Equatable, Identifiable {
    var id: String { name + value + unit }
    var name: String
    var original_term: String?
    var value: String
    var unit: String
    var normal_range: String?
    var status: String
    var plain_explanation: String
}

struct Medication: Codable, Equatable, Identifiable {
    var id: String { name + purpose }
    var name: String
    var dosage_instruction: String?
    var purpose: String
}

struct RiskAssessment: Codable, Equatable, Identifiable {
    var id: String { diagnosis + level }
    var diagnosis: String
    var level: String
    var reason: String
}

struct ExtractedInfo: Codable, Equatable {
    var diagnoses: [String]?
    var patient_name: String?
    var hospital: String?
    var date: String?
}

struct SaveReportResponse: Codable {
    var share_code: String
}

struct SSEPayload: Codable {
    var progress: Int?
    var message: String?
    var done: Bool?
    var error: String?
    var data: AnalysisResult?
}

enum MediFlowAPIError: Error, LocalizedError {
    case badURL
    case badResponse
    case server(String)
    case parseFailed
    case emptyCode

    var errorDescription: String? {
        switch self {
        case .badURL: return "The server address is invalid."
        case .badResponse: return "Could not read the server response."
        case .server(let msg): return msg
        case .parseFailed: return "Could not parse the analysis result."
        case .emptyCode: return "Please enter a share code."
        }
    }
}

final class MediFlowAPI {
    static let shared = MediFlowAPI()
    private init() {}

    func fetchReport(code: String) async throws -> AnalysisResult {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { throw MediFlowAPIError.emptyCode }
        let url = try endpoint("api/report/\(normalized)")
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 45))
        guard let http = response as? HTTPURLResponse else { throw MediFlowAPIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw MediFlowAPIError.server(serverMessage(from: data) ?? "Share code not found.")
        }
        return try JSONDecoder().decode(AnalysisResult.self, from: data)
    }

    func saveReport(_ result: AnalysisResult) async throws -> String {
        let url = try endpoint("api/save-report")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(result)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MediFlowAPIError.server(serverMessage(from: data) ?? "Could not create a share code.")
        }
        return try JSONDecoder().decode(SaveReportResponse.self, from: data).share_code
    }

    func analyzeImage(_ image: UIImage, progress: @escaping (Int, String) -> Void) async throws -> AnalysisResult {
        guard let jpeg = image.jpegData(compressionQuality: 0.88) else {
            throw MediFlowAPIError.parseFailed
        }
        let url = try endpoint("api/analyze")
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipartBody(data: jpeg, boundary: boundary, filename: "document.jpg", mime: "image/jpeg")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MediFlowAPIError.server(serverMessage(from: data) ?? "Image analysis request failed.")
        }
        guard let streamText = String(data: data, encoding: .utf8) else {
            throw MediFlowAPIError.badResponse
        }

        var finalResult: AnalysisResult?
        for block in streamText.components(separatedBy: "\n\n") {
            let line = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data: ") else { continue }
            let jsonText = String(line.dropFirst(6))
            guard let jsonData = jsonText.data(using: .utf8) else { continue }
            if let payload = try? JSONDecoder().decode(SSEPayload.self, from: jsonData) {
                if let err = payload.error { throw MediFlowAPIError.server(err) }
                if let p = payload.progress, let msg = payload.message { progress(p, msg) }
                if payload.done == true, let data = payload.data { finalResult = data }
            }
        }
        guard let finalResult else { throw MediFlowAPIError.parseFailed }
        return finalResult
    }

    private func endpoint(_ path: String) throws -> URL {
        guard
            let base = URL(string: APIConfig.baseURL),
            let url = URL(string: path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path, relativeTo: base)
        else { throw MediFlowAPIError.badURL }
        return url
    }

    private func serverMessage(from data: Data) -> String? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = json["message"] as? String ?? json["error"] as? String ?? json["detail"] as? String
        else { return nil }
        return message
    }

    private func multipartBody(data: Data, boundary: String, filename: String, mime: String) -> Data {
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}
