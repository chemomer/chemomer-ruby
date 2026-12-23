# frozen_string_literal: true

module Chemomer
  # The FFI surface of the chemomer cdylib: one anonymous module per
  # library (attach_function binds the symbols once), cached per
  # candidate list — the shape of asciichem-ruby's NativeEngine.
  #
  # The documented C ABI of chemomer 0.1.0:
  #
  #   chemomer_from_molfile  molfile → identifier string (null on error)
  #   chemomer_inchikey      molfile → InChIKey string (null on error)
  #   chemomer_string_free   releases a string returned by the ABI
  #   chemomer_last_error    → the calling thread's last error, or null
  #   chemomer_ffi_version   → the ABI version (1)
  #
  # The reaction-identity surface (the engine's RInChI layer, in every
  # engine cdylib that ships it):
  #
  #   chemomer_rinchi_from_rxn         RXNfile → RInChI string
  #   chemomer_rinchi_aux_from_rxn     RXNfile → RAuxInfo string
  #   chemomer_rinchi_short_key_from_rxn  RXNfile → Short-RInChIKey string
  #   chemomer_rinchi_long_key_from_rxn   RXNfile → Long-RInChIKey string
  #   chemomer_rinchi_web_key_from_rxn    RXNfile → Web-RInChIKey string
  #   chemomer_rinchi_from_rd          RDfile → RInChI string
  #   chemomer_rinchi_decode           (rinchi, rauxinfo) → component table
  module Bindings
    module_function

    # The FFI binding modules are built on the main Ractor and shared
    # (deep-frozen) — attached functions are callable from worker
    # Ractors. The cache is copy-on-write and shareable so a worker can
    # read it.
    def binding(kind, names)
      key = [kind, *names]
      cache = @binding_cache
      hit = cache && cache[key]
      return hit if hit

      unless main_ractor?
        raise Error,
              "chemomer: the FFI binding must be initialised on the main Ractor first " \
              "(call a Chemomer entry point once before spawning Ractors)"
      end
      klass = share(yield)
      @binding_cache = share((cache || {}).merge(key => klass))
      klass
    end

    def main_ractor?
      !defined?(Ractor) || Ractor.current == Ractor.main
    end

    def share(value)
      defined?(Ractor) ? Ractor.make_shareable(value) : value.freeze
    end

    # The main surface: attaches eagerly (every symbol is part of the
    # documented ABI) and caches per candidate list.
    def for(*names)
      binding(:main, names) { attach(names) }
    end

    # AuxInfo: the 0.1.0 ABI does not export chemomer_aux_from_molfile
    # (the Python binding reaches AuxInfo through the Rust API
    # directly). The symbol is attached on first use, so the gem
    # lights up without a change the moment an engine cdylib ships the
    # export; against a dylib without it, a clear Chemomer::Error
    # explains the gap.
    def aux(*names)
      binding(:aux, names) { attach_aux(names) }
    end

    # The reaction-identity surface: attached on first use, same
    # contract as aux — the gem lights up the moment an engine cdylib
    # ships the exports; against a dylib without them, a clear
    # Chemomer::Error explains the gap.
    def rinchi(*names)
      binding(:rinchi, names) { attach_rinchi(names) }
    end

    def attach(names)
      guard_readable(names)
      Module.new do
        extend FFI::Library

        ffi_lib(names)
        attach_function :chemomer_from_molfile, %i[string], :pointer
        attach_function :chemomer_inchikey, %i[string], :pointer
        attach_function :chemomer_string_free, %i[pointer], :void
        attach_function :chemomer_last_error, [], :pointer
        attach_function :chemomer_ffi_version, [], :uint32

        # The message of the last error on the calling thread, or nil.
        def self.last_error
          pointer = chemomer_last_error
          pointer.null? ? nil : pointer.read_string
        end
      end
    rescue LoadError => e
      raise Error, load_failure(e)
    end

    def attach_aux(names)
      guard_readable(names)
      Module.new do
        extend FFI::Library

        ffi_lib(names)
        attach_function :chemomer_aux_from_molfile, %i[string], :pointer
        # The call path needs the companions too — they exist in every
        # engine ABI version, so attaching them here is version-safe;
        # only the aux symbol above is the version-sensitive one.
        attach_function :chemomer_string_free, %i[pointer], :void
        attach_function :chemomer_last_error, [], :pointer

        def self.last_error
          pointer = chemomer_last_error
          pointer.null? ? nil : pointer.read_string
        end
      end
    rescue FFI::NotFoundError
      raise Error,
            "chemomer: the cdylib does not export chemomer_aux_from_molfile — " \
            "AuxInfo needs an engine that ships the export " \
            "(github.com/chemomer/chemomer, src/ffi.rs)"
    rescue LoadError => e
      raise Error, load_failure(e)
    end

    def attach_rinchi(names)
      guard_readable(names)
      Module.new do
        extend FFI::Library

        ffi_lib(names)
        attach_function :chemomer_rinchi_from_rxn, %i[string], :pointer
        attach_function :chemomer_rinchi_aux_from_rxn, %i[string], :pointer
        attach_function :chemomer_rinchi_short_key_from_rxn, %i[string], :pointer
        attach_function :chemomer_rinchi_long_key_from_rxn, %i[string], :pointer
        attach_function :chemomer_rinchi_web_key_from_rxn, %i[string], :pointer
        attach_function :chemomer_rinchi_from_rd, %i[string], :pointer
        attach_function :chemomer_rinchi_decode, %i[string string], :pointer
        # The call path needs the companions too — they exist in every
        # engine ABI version, so attaching them here is version-safe;
        # only the rinchi symbols above are the version-sensitive ones.
        attach_function :chemomer_string_free, %i[pointer], :void
        attach_function :chemomer_last_error, [], :pointer

        def self.last_error
          pointer = chemomer_last_error
          pointer.null? ? nil : pointer.read_string
        end
      end
    rescue FFI::NotFoundError
      raise Error,
            "chemomer: the cdylib does not export the chemomer_rinchi_* symbols — " \
            "the reaction-identity surface needs an engine that ships the exports " \
            "(github.com/chemomer/chemomer, src/ffi.rs)"
    rescue LoadError => e
      raise Error, load_failure(e)
    end

    # The ABI-v2 surface (chemomer 1.1.3+): the single-crossing RInChI
    # record with the force-equilibrium option bit, and the SMILES
    # reader. Attached on first use — a v1 cdylib keeps the v1 path.
    def record(*names)
      binding(:record, names) { attach_record(names) }
    end

    def attach_record(names)
      guard_readable(names)
      Module.new do
        extend FFI::Library

        ffi_lib(names)
        attach_function :chemomer_rinchi_record_from_rxn2, %i[string uint32], :pointer
        attach_function :chemomer_from_smiles, %i[string], :pointer
        attach_function :chemomer_string_free, %i[pointer], :void
        attach_function :chemomer_last_error, [], :pointer

        def self.last_error
          pointer = chemomer_last_error
          pointer.null? ? nil : pointer.read_string
        end
      end
    rescue FFI::NotFoundError
      raise Error,
            "chemomer: the cdylib does not export the ABI-v2 symbols — " \
            "the record/smiles surface needs chemomer 1.1.3+ (github.com/chemomer/chemomer)"
    rescue LoadError => e
      raise Error, load_failure(e)
    end

    # An explicit CHEMOMER_LIB path is one candidate; a missing or
    # unreadable file deserves the direct message rather than the
    # loader's. The default soname list is searched by the loader
    # instead — nothing to check here.
    def guard_readable(names)
      return unless names.one?

      path = names.first
      return if File.readable?(path)

      raise Error,
            "chemomer: #{path} is not readable — set CHEMOMER_LIB to the built " \
            "cdylib (cargo build --release in the chemomer checkout)"
    end

    def load_failure(error)
      "chemomer: could not load the cdylib (#{error.message}). Set CHEMOMER_LIB " \
        "to the built cdylib (cargo build --release in the chemomer checkout) or " \
        "install it on the loader path."
    end
  end
end
