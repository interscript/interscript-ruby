class Interscript::Stdlib
  module Functions
    class RababaAdapter
      @rababa_diacritizers = {}
      @mutex = Mutex.new

      class << self
        def call(output, config:)
          diacritizer = diacritizer_for(config)
          diacritizer.diacritize_text(output)
        end

        def reverse(output, config: nil)
          # The legacy rababa reverse path strips harakat directly. It does
          # not need the model loaded — keep it dependency-free so maps
          # that only call `rababa_reverse` work without Rababa installed.
          output.gsub(/[ًٌٍَُِّْ]/, "")
        end

        def reset_cache
          @mutex.synchronize { @rababa_diacritizers.clear }
        end

        private

        def diacritizer_for(config_key)
          @mutex.synchronize do
            @rababa_diacritizers[config_key] ||= build_diacritizer(config_key)
          end
        end

        # The map-level config contract (interscript-models SPEC.md §6):
        # a registered legacy config (`"200"`, from the map gems'
        # `rababa-configs`) runs the Rababa gem's CBHG model; any other
        # key shaped like an IMF model id resolves through the
        # models.yaml registry; an unshaped key keeps the legacy error
        # without touching the index (a bare URL never resolves).
        def build_diacritizer(config_key)
          if Interscript.rababa_configs.key?(config_key)
            build_legacy_diacritizer(config_key, Interscript.rababa_configs[config_key])
          elsif model_id?(config_key)
            ImfDiacritizer.new(load_imf_model(config_key))
          else
            raise Interscript::ExternalUtilError,
              "No rababa config registered under '#{config_key}'"
          end
        end

        def build_legacy_diacritizer(config_key, config_value)
          require_rababa!
          model_uri = config_value["model"]
          rababa_config = config_value["config"]
          model_path = Interscript.rababa_provision(config_key, model_uri)
          Rababa::Diacritizer.new(model_path, rababa_config)
        end

        # IMF model ids carry dash-separated parts (`ara-vocalized-2.0`);
        # legacy config keys ("200") never do, and a bare URL fails the
        # gate ('/' and ':' are not model-id characters).
        def model_id?(key)
          key.is_a?(String) && key.include?("-") && key.match?(/\A[A-Za-z0-9._-]+\z/)
        end

        # Resolve through the models.yaml registry (verified cache hit or
        # sha256-verified download) and pick the runtime by artifact kind:
        # plane zips run the K-pass plane model, everything else the IMF
        # v1 greedy decode.
        def load_imf_model(model_id)
          require "interscript/ml"
          path = Interscript::ML::IMF.resolve(model_id)
          if Interscript::ML::IMF.artifact_kind(path) == :plane
            Interscript::ML::PlaneModel.from_zip(File.binread(path))
          else
            Interscript::ML::Byt5Onnx.new(path)
          end
        end

        def require_rababa!
          return if defined?(Rababa)
          begin
            require "rababa"
          rescue LoadError
            raise Interscript::ExternalUtilError,
              "Rababa is not loaded. Please read docs/Usage_with_Rababa.adoc"
          end
        end
      end

      # Adapts an IMF runtime model (Byt5Onnx / PlaneModel, both expose
      # `translate`) to the `diacritize_text` interface the funcall calls.
      class ImfDiacritizer
        def initialize(model)
          @model = model
        end

        def diacritize_text(text)
          @model.translate(text)
        end
      end
    end
  end
end
