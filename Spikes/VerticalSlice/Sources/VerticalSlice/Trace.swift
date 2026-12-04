enum Completion: Equatable {
    case success(SearchResult)
    case failure
}

enum Operation: Equatable {
    case queryChanged(String)
    case complete(RequestID, Completion)
    case advanceTime(milliseconds: Int)
}

struct TraceStep: Codable, Equatable {
    let operation: Operation
    let virtualTimeMilliseconds: Int

    init(_ operation: Operation, virtualTimeMilliseconds: Int) {
        self.operation = operation
        self.virtualTimeMilliseconds = virtualTimeMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case kind, name, payload, requestID, result, response, milliseconds, virtualTimeMilliseconds
    }

    private enum Kind: String, Codable {
        case action, completion, advanceTime
    }

    private enum Outcome: String, Codable {
        case success, failure
    }

    private struct QueryPayload: Codable {
        let query: String
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        virtualTimeMilliseconds = try values.decode(Int.self, forKey: .virtualTimeMilliseconds)
        switch try values.decode(Kind.self, forKey: .kind) {
        case .action:
            guard try values.decode(String.self, forKey: .name) == "queryChanged" else {
                throw DecodingError.dataCorruptedError(forKey: .name, in: values, debugDescription: "Unknown action")
            }
            operation = .queryChanged(try values.decode(QueryPayload.self, forKey: .payload).query)
        case .completion:
            let id = try values.decode(RequestID.self, forKey: .requestID)
            switch try values.decode(Outcome.self, forKey: .result) {
            case .success:
                operation = .complete(id, .success(try values.decode(SearchResult.self, forKey: .response)))
            case .failure:
                operation = .complete(id, .failure)
            }
        case .advanceTime:
            operation = .advanceTime(milliseconds: try values.decode(Int.self, forKey: .milliseconds))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(virtualTimeMilliseconds, forKey: .virtualTimeMilliseconds)
        switch operation {
        case let .queryChanged(query):
            try values.encode(Kind.action, forKey: .kind)
            try values.encode("queryChanged", forKey: .name)
            try values.encode(QueryPayload(query: query), forKey: .payload)
        case let .complete(id, completion):
            try values.encode(Kind.completion, forKey: .kind)
            try values.encode(id, forKey: .requestID)
            switch completion {
            case let .success(response):
                try values.encode(Outcome.success, forKey: .result)
                try values.encode(response, forKey: .response)
            case .failure:
                try values.encode(Outcome.failure, forKey: .result)
            }
        case let .advanceTime(milliseconds):
            try values.encode(Kind.advanceTime, forKey: .kind)
            try values.encode(milliseconds, forKey: .milliseconds)
        }
    }
}

struct TraceDocument: Codable {
    static let currentVersion = 1

    let schemaVersion: Int
    let trace: [TraceStep]

    init(trace: [TraceStep]) {
        self.schemaVersion = Self.currentVersion
        self.trace = trace
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: values, debugDescription: "Unsupported trace schema")
        }
        trace = try values.decode([TraceStep].self, forKey: .trace)
    }
}
