import Foundation
import llama

enum ExecutionMode: String, CaseIterable {
    case cpu = "CPU only"
    case gpu = "Request GPU offload"
}

struct Generation {
    let text: String
    let tokens: Int
    let seconds: Double
    var tokensPerSecond: Double { seconds > 0 ? Double(tokens) / seconds : 0 }
}

private struct RuntimeError: LocalizedError {
    let errorDescription: String?
    init(_ english: String, _ german: String) {
        errorDescription = Language.preferred.say(english, german)
    }
}

// All native calls are synchronous and isolated to this actor.
actor LlamaRuntime {
    private var model: OpaquePointer?
    private var offload = false
    private let capacity = 1024
    private let limit = 64

    private var initialized = false

    deinit {
        if let model { llama_model_free(model) }
        if initialized { llama_backend_free() }
    }

    func unload() {
        if let model { llama_model_free(model) }
        model = nil
    }

    func load(_ file: URL, mode: ExecutionMode) throws {
        unload()
        if !initialized {
            llama_backend_init()
            initialized = true
        }
        offload = mode == .gpu
        if offload && !llama_supports_gpu_offload() {
            throw RuntimeError("GPU offload is unavailable. Select CPU only.",
                               "GPU-Auslagerung ist nicht verfügbar. Wähle „Nur CPU“.")
        }
        var params = llama_model_default_params()
        params.n_gpu_layers = offload ? -1 : 0
        guard let loaded = llama_model_load_from_file(file.path, params) else {
            throw RuntimeError("Could not load \(file.lastPathComponent). Check the GGUF file and available memory.",
                               "Modell konnte nicht geladen werden. Prüfe die GGUF-Datei und den verfügbaren Speicher.")
        }
        model = loaded
    }

    func generate(_ prompt: String) throws -> Generation {
        guard let model, let vocab = llama_model_get_vocab(model) else {
            throw RuntimeError("Load a model before generating.",
                               "Lade zuerst ein Modell.")
        }
        let start = ProcessInfo.processInfo.systemUptime
        let tokens = try tokenize(prompt, vocab: vocab)
        var params = llama_context_default_params()
        params.n_ctx = UInt32(capacity)
        params.n_batch = UInt32(capacity)
        params.n_threads = 4
        params.n_threads_batch = 4
        params.offload_kqv = offload
        params.op_offload = offload
        guard let context = llama_init_from_model(model, params) else {
            throw RuntimeError("Could not create the inference context.",
                               "Inferenzkontext konnte nicht erstellt werden.")
        }
        defer { llama_free(context) }
        guard let batch = llama_batch_ext_init(context) else {
            throw RuntimeError("Could not allocate the token batch.",
                               "Tokenspeicher konnte nicht reserviert werden.")
        }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_init_greedy() else {
            throw RuntimeError("Could not create the greedy sampler.",
                               "Greedy-Sampler konnte nicht erstellt werden.")
        }
        defer { llama_sampler_free(sampler) }

        var position: Int32 = 0
        func decode(_ input: [llama_token]) throws {
            llama_batch_ext_clear(batch)
            for (offset, token) in input.enumerated() {
                let index = llama_batch_ext_add_token(batch, 0, token)
                guard index >= 0, llama_batch_ext_set_pos(batch, index, &position),
                      llama_batch_ext_set_output_logits(batch, index, offset == input.count - 1) else {
                    throw RuntimeError("Could not prepare token at position \(position).",
                               "Token an Position \(position) konnte nicht vorbereitet werden.")
                }
                position += 1
            }
            let code = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard code == 0 else { throw RuntimeError("Decode failed with code \(code).",
                               "Dekodierung mit Fehlercode \(code) fehlgeschlagen.") }
        }

        try decode(tokens)
        var bytes = [CChar]()
        var piece = [CChar](repeating: 0, count: 128)
        var count = 0
        while count < limit {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            guard token >= 0 else { throw RuntimeError("Sampling failed.",
                               "Tokenauswahl fehlgeschlagen.") }
            if llama_vocab_is_eog(vocab, token) { break }
            var size = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if size < 0 {
                piece = Array(repeating: 0, count: -Int(size))
                size = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            }
            guard size >= 0 else { throw RuntimeError("Could not read the generated token.",
                               "Token konnte nicht gelesen werden.") }
            bytes.append(contentsOf: piece.prefix(Int(size)))
            count += 1
            if count < limit { try decode([token]) }
        }
        // A Unicode scalar can span multiple token pieces.
        let text = String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return Generation(text: text, tokens: count, seconds: ProcessInfo.processInfo.systemUptime - start)
    }

    private func tokenize(_ prompt: String, vocab: OpaquePointer) throws -> [llama_token] {
        // Qwen2.5 Instruct, single user turn with the default system message.
        let chat = """
        <|im_start|>system
        You are Qwen, created by Alibaba Cloud. You are a helpful assistant.<|im_end|>
        <|im_start|>user
        \(prompt)<|im_end|>
        <|im_start|>assistant

        """
        guard let length = Int32(exactly: chat.utf8.count) else { throw RuntimeError("Prompt too long.",
                               "Eingabe zu lang.") }
        var tokens = [llama_token](repeating: 0, count: capacity - limit)
        let count = llama_tokenize(vocab, chat, length, &tokens, Int32(capacity - limit), false, true)
        guard count != 0, count != Int32.min else { throw RuntimeError("Tokenization failed.",
                               "Tokenisierung fehlgeschlagen.") }
        guard count > 0 else {
            throw RuntimeError("Shorten the prompt. The formatted input needs \(-count) tokens and 960 fit.",
                               "Kürze die Eingabe. Sie benötigt \(-count) Token, verfügbar sind 960.")
        }
        return Array(tokens.prefix(Int(count)))
    }
}
