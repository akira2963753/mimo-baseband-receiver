/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    SRAM_512X45.v
* Project:      MIMO Baseband Receiver
* Module:       SRAM_512X45
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Single port memory of 512 words x 45 bits, shared by the modules of this project. With SRAM_MACRO defined, the macro of the
// process library is used. Its instance is in sram_macro.vh, which is not in the repository.
module SRAM_512X45 (
    input clk,
    input enable,
    input write, // 1: write, 0: read
    input [8:0] addr,
    input [44:0] wdata,

    output [44:0] rdata // one cycle after the address, unknown after a write
);

    `ifdef SRAM_MACRO
        `include "sram_macro.vh"
    `else
        reg [44:0] mem [0:511];
        reg [44:0] read_data;

        assign rdata = read_data;

        always @(posedge clk) begin
            if(enable && write) begin
                mem[addr] <= wdata;
                read_data <= {45{1'bx}};
            end
            else if(enable) read_data <= mem[addr];
        end
    `endif

endmodule
