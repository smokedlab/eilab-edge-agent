import llama

enum LlamaRuntime {

    static let gpuOffloadSupported: Bool = {
        llama_backend_init()
        return llama_supports_gpu_offload()
    }()

}
