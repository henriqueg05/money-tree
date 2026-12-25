import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// The one place that talks to the model built into the system. It runs on the device, and nothing
// is logged here. It only answers: whoever asks decides what to do with the answer.

/// One thing to decide: the answer is one of the choices.
public struct ModelField: Equatable, Sendable {
    public var name: String
    public var choices: [String]
    public init(name: String, choices: [String]) { self.name = name; self.choices = choices }
}

public protocol LocalModel: Sendable {
    var isAvailable: Bool { get }
    /// One choice for each field, by the field's name.
    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String]
}

public struct OnDeviceModel: LocalModel {
    public struct Unavailable: Error {}

    public init() {}

    public var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    public func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *), isAvailable {
            let properties = fields.map {
                DynamicGenerationSchema.Property(name: $0.name, schema: DynamicGenerationSchema(name: "\($0.name)Choice", anyOf: $0.choices))
            }
            let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Answer", properties: properties), dependencies: [])
            let session = LanguageModelSession(instructions: instructions)
            let content = try await session.respond(to: prompt, schema: schema).content
            var out: [String: String] = [:]
            for field in fields { out[field.name] = try content.value(String.self, forProperty: field.name) }
            return out
        }
        #endif
        throw Unavailable()
    }
}
