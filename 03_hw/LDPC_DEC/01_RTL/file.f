-sverilog ./LDPC_DEC.v
-sverilog ../../SRAM_16X96.v
-sverilog ../00_TESTBED/PATTERN.sv
-sverilog ../00_TESTBED/TESTBED.sv

// Uncomment to use the SRAM macro
// +define+SRAM_MACRO
// +incdir+../../
// -v ../../sram.v
