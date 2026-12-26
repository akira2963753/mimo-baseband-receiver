/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    DEINTER.v
* Project:      MIMO Baseband Receiver
* Module:       DEINTER
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Puts the 1944 LLRs of a data symbol back into the order of the three codewords: LLR i of the codewords is at position
// p = 1201 i mod 1944 of the symbol.
//
// The LLRs go into the SRAM in the order in which they arrive, 8 per word. For every codeword the whole symbol is read once,
// and the collector keeps only the LLRs of this codeword. Then it is sent, 27 LLRs at a time.
//
// The collector has 27 banks of 24 LLRs. LLR p belongs to bank p mod 27. 1944 is a multiple of 27, so the 27 LLRs of one
// output are always in 27 different banks, and the wiring from the banks to the output never changes.
module DEINTER (
    input clk_fast, // 1.6 GHz, for in_*
    input clk, // 400 MHz
    input rst_n,
    input in_valid,
    input [6:0] in_k, // 0 to 121 in this order
    input [79:0] in_llr, // S3.1, layer i, bit b in [5*(4*i + b) +: 5]
    input out_ready,

    output reg out_valid,
    output reg [1:0] out_cw,
    output reg [134:0] out_llr // S3.1, LLR j in [5*j +: 5]
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam [6:0] LAST_K = 7'd121; // only the first 8 of its 16 LLRs are used
    localparam [7:0] LAST_WORD = 8'd242;
    localparam [4:0] LAST_COLUMN = 5'd23;

    genvar b, j;

    // FIFO
    wire fifo_empty, fifo_pop;
    wire [6:0] fifo_k;
    wire [79:0] fifo_llr;

    // Write into the SRAM
    wire write_en, write_end;
    reg write_symbol; // half of the SRAM
    reg write_half; // of the 16 LLRs
    wire [39:0] write_llr;

    // Read from the SRAM
    wire read_en, read_end;
    reg [1:0] stored; // complete symbols that are still needed
    reg read_symbol;
    reg [1:0] read_cw;
    reg [7:0] read_word;
    wire [44:0] sram_rdata;

    // Collector, one cycle after the read
    reg load_valid, load_end;
    reg [1:0] load_cw;
    reg [4:0] load_bank; // bank of the first LLR of the word, p mod 27
    reg [6:0] load_column; // 25 * (p / 27) mod 72
    wire [6:0] next_column; // the same for p + 27

    // Output
    reg full; // the collector holds a complete codeword
    reg [4:0] send_column;
    wire send_en;
    wire [134:0] bank_llr;
    wire [134:0] send_llr;

    // Modulo 72 of a number below 144
    function [6:0] mod72;
        input [7:0] value;
        reg [7:0] reduced;
        begin
            reduced = value - 8'd72;
            mod72 = (value >= 8'd72)? reduced[6:0] : value[6:0];
        end
    endfunction

    //=============================================================
    //                    FIFO: 1.6 GHz to 400 MHz
    //=============================================================
    DEINTER_FIFO u_fifo (
        .clk_write(clk_fast),
        .clk_read(clk),
        .rst_n(rst_n),
        .write_en(in_valid),
        .write_data({in_k, in_llr}),
        .read_en(fifo_pop),
        .empty(fifo_empty),
        .read_data({fifo_k, fifo_llr})
    );

    //=============================================================
    //                    Write into the SRAM
    //=============================================================
    // Nothing can stop the LLRs, so a write always goes before a read
    assign write_en = ~fifo_empty;
    assign write_end = write_en & (fifo_k == LAST_K);
    assign fifo_pop = write_en & (write_half | write_end);
    assign write_llr = (write_half)? fifo_llr[79:40] : fifo_llr[39:0];

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            write_half <= 1'b0;
            write_symbol <= 1'b0;
        end
        else if(write_en) begin
            write_half <= ~write_half & ~write_end;
            write_symbol <= write_symbol ^ write_end;
        end
    end

    SRAM_512X45 u_sram (
        .clk(clk),
        .enable(write_en | read_en),
        .write(write_en),
        .addr((write_en)? {write_symbol, fifo_k, write_half} : {read_symbol, read_word}),
        .wdata({5'd0, write_llr}),
        .rdata(sram_rdata)
    );

    //=============================================================
    //                     Read from the SRAM
    //=============================================================
    // load_end: the collector is full in the next cycle
    assign read_en = ~write_en & (stored != 2'd0) & ~full & ~load_end;
    assign read_end = read_en & (read_word == LAST_WORD);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            read_word <= 8'd0;
            read_cw <= 2'd0;
            read_symbol <= 1'b0;
            stored <= 2'd0;
        end
        else begin
            if(read_en) read_word <= (read_end)? 8'd0 : read_word + 8'd1;
            if(read_end) read_cw <= (read_cw == 2'd2)? 2'd0 : read_cw + 2'd1;

            // A write and a read never happen in the same cycle
            if(write_end) stored <= stored + 2'd1;
            else if(read_end && read_cw == 2'd2) begin
                stored <= stored - 2'd1;
                read_symbol <= ~read_symbol;
            end
        end
    end

    //=============================================================
    //                          Collector
    //=============================================================
    assign next_column = mod72({1'b0, load_column} + 8'd25);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            load_valid <= 1'b0;
            load_end <= 1'b0;
            load_cw <= 2'd0;
            load_bank <= 5'd0;
            load_column <= 7'd0;
        end
        else begin
            load_valid <= read_en;
            load_end <= read_end;
            if(read_en) load_cw <= read_cw;

            // The next word starts 8 positions later
            if(load_end) begin
                load_bank <= 5'd0;
                load_column <= 7'd0;
            end
            else if(load_valid && load_bank >= 5'd19) begin
                load_bank <= load_bank - 5'd19;
                load_column <= next_column;
            end
            else if(load_valid) load_bank <= load_bank + 5'd8;
        end
    end

    generate
        for(b = 0; b < 27; b = b + 1) begin: bank
            DEINTER_BANK #(
                .BANK(b)
            ) u_bank (
                .clk(clk),
                .load_valid(load_valid),
                .load_cw(load_cw),
                .load_bank(load_bank),
                .load_column(load_column),
                .next_column(next_column),
                .load_llr(sram_rdata[39:0]),
                .send_column(send_column),
                .send_llr(bank_llr[5*b +: 5])
            );
        end

        // LLR j of a column is at position 1201 j plus a multiple of 27
        for(j = 0; j < 27; j = j + 1) begin: wiring
            assign send_llr[5*j +: 5] = bank_llr[5*((1201 * j) % 27) +: 5];
        end
    endgenerate

    //=============================================================
    //                           Output
    //=============================================================
    assign send_en = full & (~out_valid | out_ready);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            full <= 1'b0;
            send_column <= 5'd0;
        end
        else if(load_end) full <= 1'b1;
        else if(send_en) begin
            full <= (send_column != LAST_COLUMN);
            send_column <= (send_column == LAST_COLUMN)? 5'd0 : send_column + 5'd1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_cw <= 2'd0;
            out_llr <= 135'd0;
        end
        else if(send_en) begin
            out_valid <= 1'b1;
            out_cw <= load_cw;
            out_llr <= send_llr;
        end
        else if(out_ready) begin
            out_valid <= 1'b0;
            out_cw <= 2'd0;
            out_llr <= 135'd0;
        end
    end

endmodule

// One bank of the collector. It takes at most one of the 8 LLRs of a word.
module DEINTER_BANK #(
    parameter BANK = 0
) (
    input clk,
    input load_valid,
    input [1:0] load_cw,
    input [4:0] load_bank,
    input [6:0] load_column,
    input [6:0] next_column,
    input [39:0] load_llr,
    input [4:0] send_column,

    output [4:0] send_llr
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // LLR i = 1753 p mod 1944 of the three codewords is at position p, because 1201 * 1753 mod 1944 = 1.
    // It is in column i / 27. For p = 27 a + BANK this is (25 a + OFFSET) mod 72.
    localparam [6:0] OFFSET = ((1753 * BANK) % 1944) / 27;
    localparam [4:0] INDEX = BANK;

    reg [4:0] mem [0:23];
    wire wrapped; // this bank comes after bank 26 in the word
    wire [4:0] place; // in the word, 0 to 7 if the word has an LLR for this bank
    wire [7:0] column_sum;
    wire [6:0] column; // 0 to 71, in the three codewords
    wire [1:0] cw;
    wire [6:0] cw_start;
    wire [6:0] cw_column; // 0 to 23

    //=============================================================
    //                            Write
    //=============================================================
    assign wrapped = (INDEX < load_bank);
    assign place = (wrapped)? INDEX + 5'd27 - load_bank : INDEX - load_bank;

    assign column_sum = {1'b0, (wrapped)? next_column : load_column} + {1'b0, OFFSET};
    assign column = (column_sum >= 8'd72)? column_sum[6:0] - 7'd72 : column_sum[6:0];
    assign cw = (column >= 7'd48)? 2'd2 : (column >= 7'd24)? 2'd1 : 2'd0;
    assign cw_start = (cw == 2'd2)? 7'd48 : (cw == 2'd1)? 7'd24 : 7'd0;
    assign cw_column = column - cw_start;

    always @(posedge clk) begin
        if(load_valid && place < 5'd8 && cw == load_cw) mem[cw_column[4:0]] <= load_llr[5*place[2:0] +: 5];
    end

    //=============================================================
    //                             Read
    //=============================================================
    assign send_llr = mem[send_column];

endmodule

// 8 words, from clk_write to clk_read. There is no full flag, because the writing side can not wait.
module DEINTER_FIFO (
    input clk_write,
    input clk_read,
    input rst_n,
    input write_en,
    input [86:0] write_data,
    input read_en,

    output empty,
    output [86:0] read_data
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    reg [86:0] mem [0:7];
    reg [3:0] write_ptr, read_ptr;
    wire [3:0] next_write_ptr;
    reg [3:0] write_gray; // only one bit changes at a time, so the other clock never sees a wrong pointer
    reg [3:0] sync_gray [0:1];

    //=============================================================
    //                          Write Clock
    //=============================================================
    assign next_write_ptr = write_ptr + 4'd1;

    always @(posedge clk_write or negedge rst_n) begin
        if(!rst_n) begin
            write_ptr <= 4'd0;
            write_gray <= 4'd0;
        end
        else if(write_en) begin
            write_ptr <= next_write_ptr;
            write_gray <= next_write_ptr ^ {1'b0, next_write_ptr[3:1]};
        end
    end

    always @(posedge clk_write) begin
        if(write_en) mem[write_ptr[2:0]] <= write_data;
    end

    //=============================================================
    //                          Read Clock
    //=============================================================
    assign empty = (sync_gray[1] == (read_ptr ^ {1'b0, read_ptr[3:1]}));
    assign read_data = mem[read_ptr[2:0]];

    always @(posedge clk_read or negedge rst_n) begin
        if(!rst_n) begin
            sync_gray[0] <= 4'd0;
            sync_gray[1] <= 4'd0;
            read_ptr <= 4'd0;
        end
        else begin
            sync_gray[0] <= write_gray;
            sync_gray[1] <= sync_gray[0];
            if(read_en) read_ptr <= read_ptr + 4'd1;
        end
    end

endmodule
