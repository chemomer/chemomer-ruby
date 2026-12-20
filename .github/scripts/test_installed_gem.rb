# frozen_string_literal: true

# The installed-gem smoke (the release train's per-platform job): the
# bundled cdylib loads without CHEMOMER_LIB or any Rust toolchain and
# answers the documented C ABI.

require "chemomer"

abort "smoke: CHEMOMER_LIB must stay unset" if ENV["CHEMOMER_LIB"]

bundled = Chemomer.bundled_lib
abort "smoke: the gem does not bundle the engine cdylib" if bundled.nil?
abort "smoke: bundled cdylib missing at #{bundled}" unless File.file?(bundled)

WATER = [
  "water",
  "  AsciiChem",
  "",
  "  1  0  0  0  0  0  0  0  0  0999 V2000",
  "   12.0000   12.0000    0.0000 O   0  0  0  0  0  0  0  0  0  0  0  0  0",
  "M  END",
  ""
].join("\n").freeze

inchi, inchikey = Chemomer.from_molfile(WATER)
abort "smoke: wrong InChI #{inchi.inspect}" unless inchi == "InChI=1S/H2O/h1H2"
abort "smoke: wrong InChIKey #{inchikey.inspect}" unless inchikey == "XLYOFNOQVPJJNP-UHFFFAOYSA-N"
abort "smoke: ABI version is #{Chemomer.ffi_version}" unless Chemomer.ffi_version == 2
abort "smoke: SMILES water mismatch" unless Chemomer.from_smiles("O") == "InChI=1S/H2O/h1H2"
aux = Chemomer.aux_from_molfile(WATER)
abort "smoke: AuxInfo mismatch #{aux.inspect}" unless aux == "AuxInfo=1/0/N:1/rA:1nO/rB:/rC:12,12,0;"

puts "chemomer smoke: bundled cdylib loaded, ABI #{Chemomer.ffi_version} ok"
