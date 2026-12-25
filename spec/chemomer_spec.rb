# frozen_string_literal: true

require "spec_helper"

RSpec.describe Chemomer do
  # The engine's own V2000 water fixture (chemomer/src/ffi.rs).
  WATER = [
    "water",
    "  AsciiChem",
    "",
    "  1  0  0  0  0  0  0  0  0  0999 V2000",
    "   12.0000   12.0000    0.0000 O   0  0  0  0  0  0  0  0  0  0  0  0  0",
    "M  END",
    ""
  ].join("\n").freeze

  it "ships the {engine semver}.{runtime version}" do
    # The engine is 1.0.0; the 4th segment counts this gem's
    # runtime-only revisions (reset at the engine's 1.0.0 major; rides the 1.1.18 engine).
    expect(described_class::VERSION).to match(/\A1\.1\.18\.\d+\z/)
  end

  it "exposes the binding surface" do
    expect(described_class).to respond_to(:from_molfile)
    expect(described_class).to respond_to(:aux_from_molfile)
    expect(described_class).to respond_to(:rinchi_from_rxn)
    expect(described_class).to respond_to(:rinchi_from_rd)
    expect(described_class).to respond_to(:rinchi_decode)
    expect(described_class).to respond_to(:ffi_version)
  end

  it "refuses an unreadable library path" do
    expect { Chemomer::Bindings.for("/nonexistent/libchemomer.so") }
      .to raise_error(Chemomer::Error, /not readable/)
  end

  # The Ractor boundary: global read-only content is published from
  # the main Ractor and read everywhere; a worker never writes. Each
  # example publishes under its own key — a publication is permanent
  # for the process.
  describe "Global content" do
    it "deep-freezes a table so Ractors may read it" do
      table = Chemomer::Global.freeze(nested: { "H" => [1] })
      expect(table).to be_frozen
      expect(table[:nested]).to be_frozen
      expect(table[:nested]["H"]).to be_frozen
    end

    it "publishes from the main Ractor and reads back" do
      key = [:spec, "publish"]
      expect(Chemomer::Global[key]).to be_nil
      published = Chemomer::Global.publish(key, { darwin: %w[libchemomer.dylib] })
      expect(published).to eq({ darwin: %w[libchemomer.dylib] })
      expect(Chemomer::Global[key]).to be_frozen.and eq(published)
    end

    it "reads a published value from a worker Ractor and refuses a worker write", if: defined?(Ractor) do
      Chemomer::Global.publish([:spec, "worker-read"], { water: "H2O" })
      Chemomer::Error # loaded on the main Ractor before the worker raises it
      r = Ractor.new do
        read = Chemomer::Global[[:spec, "worker-read"]]
        write = begin
          Chemomer::Global.publish([:spec, "worker-write"], 1)
          "published"
        rescue Chemomer::Error => e
          e.message
        end
        [read, write]
      end
      read, write = r.respond_to?(:value) ? r.value : r.take
      expect(read).to eq({ water: "H2O" })
      expect(write).to match(/main Ractor/)
    end
  end

  # The real-library check mirrors the native_engine spec of
  # asciichem-ruby: set CHEMOMER_LIB to the built cdylib (cargo build
  # --release in the chemomer checkout) to run it. CI does exactly
  # that; without the variable the group skips so the suite stays
  # green on any machine.
  lib = ENV.fetch("CHEMOMER_LIB", nil)
  next unless lib

  describe "against a built cdylib" do
    it "resolves the configured library" do
      expect(described_class.lib).to eq([lib])
    end

    it "derives the water identity" do
      expect(described_class.from_molfile(WATER))
        .to eq(["InChI=1S/H2O/h1H2", "XLYOFNOQVPJJNP-UHFFFAOYSA-N"])
    end

    it "reports the C ABI version" do
      expect(described_class.ffi_version).to eq(2)
    end

    it "raises the engine's last_error on a malformed molfile" do
      expect { described_class.from_molfile("not a molfile") }
        .to raise_error(Chemomer::Error)
    end

    it "derives the water AuxInfo line when the cdylib exports it" do
      begin
        aux = described_class.aux_from_molfile(WATER)
      rescue Chemomer::Error => e
        raise e unless e.message.include?("chemomer_aux_from_molfile")

        skip "the cdylib does not export chemomer_aux_from_molfile yet — " \
             "AuxInfo lands with the engine export"
      end
      expect(aux).to eq("AuxInfo=1/0/N:1/rA:1nO/rB:/rC:12,12,0;")
    end

    # The reaction-identity surface: same graceful-absence contract as
    # AuxInfo — the specs light up when an engine cdylib ships the
    # chemomer_rinchi_* exports. The corpus gate (spec/corpus_oracle_spec.rb)
    # owns the byte-level gate; these pin the Ruby-side shapes.
    describe "the rinchi surface" do
      WATER_RXN = [
        "$RXN",
        "water-is-water",
        "  chemomer",
        "",
        "  1  1",
        "$MOL",
        "",
        "  AsciiChem",
        "",
        "  1  0  0  0  0  0  0  0  0  0999 V2000",
        "   12.0000   12.0000    0.0000 O   0  0  0  0  0  0  0  0  0  0  0  0  0",
        "M  END",
        "$MOL",
        "",
        "  AsciiChem",
        "",
        "  1  0  0  0  0  0  0  0  0  0999 V2000",
        "   12.0000   12.0000    0.0000 O   0  0  0  0  0  0  0  0  0  0  0  0  0",
        "M  END",
        ""
      ].join("\n").freeze

      def with_rinchi_exports
        # The probe runs OUTSIDE any expectation, so an engine
        # predating the exports skips the whole example instead of
        # failing its first assertion.
        described_class.rinchi_decode("RInChI=1.00.1S/H2O/h1H2<>H2O/h1H2/d+", "")
        yield
      rescue Chemomer::Error => e
        raise e unless e.message.include?("does not export")

        skip "the cdylib does not export the chemomer_rinchi_* symbols yet — " \
             "the reaction-identity surface lands with the engine exports"
      end

      it "derives the five identity lines from an RXNfile" do
        with_rinchi_exports do
          rinchi, rauxinfo, rinchikey, long_key, web_key = described_class.rinchi_from_rxn(WATER_RXN)
          expect(rinchi).to eq("RInChI=1.00.1S/H2O/h1H2<>H2O/h1H2/d+")
          expect(rauxinfo)
            .to eq("RAuxInfo=1.00.1/0/N:1/rA:1nO/rB:/rC:12,12,0;<>0/N:1/rA:1nO/rB:/rC:12,12,0;")
          expect(rinchikey)
            .to eq("Short-RInChIKey=SA-FUHFF-XLYOFNOQVP-XLYOFNOQVP-UHFFFADPSC-NUHFF-NUHFF-NUHFF-ZZZ")
          expect(long_key)
            .to eq("Long-RInChIKey=SA-FUHFF-XLYOFNOQVPJJNP-UHFFFAOYSA-N--XLYOFNOQVPJJNP-UHFFFAOYSA-N")
          expect(web_key).to eq("Web-RInChIKey=XLYOFNOQVPJJNPIXP-NUHFFFADPSCTJSA")
        end
      end

      it "decodes a RInChI string into the component hash" do
        with_rinchi_exports do
          decoded = described_class.rinchi_decode("RInChI=1.00.1S/H2O/h1H2<>H2O/h1H2/d+")
          expect(decoded["directionality"]).to eq("directional")
          expect(decoded["reactants"]).to eq([
            { "inchi" => "InChI=1S/H2O/h1H2", "aux" => "", "inchikey" => "XLYOFNOQVPJJNP-UHFFFAOYSA-N" }
          ])
          expect(decoded["products"]).to eq(decoded["reactants"])
          expect(decoded["agents"]).to be_empty
        end
      end

      it "raises the engine's last_error on a malformed RXNfile" do
        with_rinchi_exports do
          expect { described_class.rinchi_from_rxn("not an rxnfile") }
            .to raise_error(Chemomer::Error, /\$RXN/)
        end
      end
    end

    # The ABI-v2 surface: the single-crossing record with the
    # force-equilibrium option, and the SMILES reader.
    describe "the record/smiles surface" do
      def with_record_exports
        described_class.ffi_version
        yield
      rescue Chemomer::Error => e
        raise e unless e.message.include?("does not export")

        skip "the cdylib does not export the ABI-v2 symbols yet"
      end

      it "carries the record and the equilibrium option" do
        with_record_exports do
          record = described_class.rinchi_record_from_rxn(WATER_RXN)
          expect(record["rinchi"]).to eq("RInChI=1.00.1S/H2O/h1H2<>H2O/h1H2/d+")
          equil = described_class.rinchi_record_from_rxn(WATER_RXN, force_equilibrium: true)
          expect(equil["rinchi"]).to eq("RInChI=1.00.1S/H2O/h1H2<>H2O/h1H2/d=")
          expect(equil["rinchikey"])
            .to eq("Short-RInChIKey=SA-EUHFF-XLYOFNOQVP-XLYOFNOQVP-UHFFFADPSC-NUHFF-NUHFF-NUHFF-ZZZ")
          expect(equil["longKey"])
            .to eq("Long-RInChIKey=SA-EUHFF-XLYOFNOQVPJJNP-UHFFFAOYSA-N--XLYOFNOQVPJJNP-UHFFFAOYSA-N")
          expect(equil["webKey"]).to eq("Web-RInChIKey=XLYOFNOQVPJJNPIXP-NUHFFFADPSCTJSA")
        end
      end

      it "derives the identity from a SMILES string" do
        with_record_exports do
          expect(described_class.from_smiles("O"))
            .to eq("InChI=1S/H2O/h1H2")
          expect(described_class.from_smiles("c1ccccc1"))
            .to eq("InChI=1S/C6H6/c1-2-4-6-5-3-1/h1-6H")
        end
      end
    end

    # Ractor support: the FFI binding is global read-only content —
    # built on the main Ractor, published through Global — and a
    # worker Ractor derives identities through it.
    describe "Ractor support", if: defined?(Ractor) do
      def ractor_result(ractor)
        ractor.respond_to?(:value) ? ractor.value : ractor.take
      end

      # One main-Ractor call per entry point publishes its binding
      # through Global and loads the Ruby modules behind it (Ruby 3.3
      # forbids autoload in a worker); the workers then read the
      # published modules.
      def water_rxn
        (["$RXN", "water-is-water", "  chemomer", "", "  1  1", "$MOL", WATER.chomp, "$MOL", WATER.chomp].join("\n") + "\n").freeze
      end

      it "derives the water identity in a worker Ractor" do
        described_class.from_molfile(WATER)
        r = Ractor.new(WATER) { |m| Chemomer.from_molfile(m) }
        expect(ractor_result(r)).to eq(["InChI=1S/H2O/h1H2", "XLYOFNOQVPJJNP-UHFFFAOYSA-N"])
      end

      it "derives AuxInfo and the SMILES identity in a worker Ractor" do
        described_class.aux_from_molfile(WATER)
        described_class.from_smiles("O")
        r = Ractor.new(WATER) { |m| [Chemomer.aux_from_molfile(m), Chemomer.from_smiles("O")] }
        expect(ractor_result(r)).to eq([described_class.aux_from_molfile(WATER), described_class.from_smiles("O")])
      end

      it "derives the RInChI lines and the decode table in a worker Ractor" do
        rxn = water_rxn
        lines = described_class.rinchi_from_rxn(rxn)
        decoded_on_main = described_class.rinchi_decode(lines[0], lines[1])
        r = Ractor.new(rxn) { |text| Chemomer.rinchi_from_rxn(text) }
        expect(ractor_result(r)).to eq(lines)

        decoded = Ractor.new([lines[0], lines[1]].freeze) do |pair|
          Chemomer.rinchi_decode(pair[0], pair[1])
        end
        expect(ractor_result(decoded)).to eq(decoded_on_main)
      end
    end
  end
end
