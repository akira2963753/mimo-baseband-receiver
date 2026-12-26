/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    SRAM_16X96.v
* Project:      MIMO Baseband Receiver
* Module:       SRAM_16X96
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Single port memory of 16 words x 96 bits, shared by the modules of this project. With SRAM_MACRO defined, the macro of the
// process library is used. Its instance is in sram_macro_16x96.vh, which is not in the repository.
module SRAM_16X96 (
    input clk,
    input enable,
    input write, // 1: write, 0: read
    input [3:0] addr,
    input [95:0] wdata,

    output [95:0] rdata // one cycle after the address, unknown after a write
);

    `ifdef SRAM_MACRO
        `include "sram_macro_16x96.vh"
    `else
        reg [95:0] mem [0:15];
        reg [95:0] read_data;

        assign rdata = read_data;

        always @(posedge clk) begin
            if(enable && write) begin
                mem[addr] <= wdata;
                read_data <= {96{1'bx}};
            end
            else if(enable) read_data <= mem[addr];
        end
    `endif

endmodule
