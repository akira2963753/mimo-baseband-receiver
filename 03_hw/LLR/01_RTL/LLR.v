/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    LLR.v
* Project:      MIMO Baseband Receiver
* Module:       LLR
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// LLR = +-(in_other - in_ped) / sigma2 of 16 bits. Every bit has its own lane, so one vector is accepted in every cycle
// and no FIFO is needed between MIMO_DET and this module.
module LLR (
    input clk,
    input rst_n,
    input in_valid,
    input [6:0] in_k,
    input [15:0] in_x, // layer i in [4*i +: 4]
    input [6:0] in_ped, // U1.6
    input [111:0] in_other, // U1.6, layer i, bit b (0: MSB) in [7*(4*i + b) +: 7], never less than in_ped
    input [4:0] in_inv_n0, // U5.0, 1 / sigma2

    output reg out_valid,
    output reg [6:0] out_k,
    output [79:0] out_llr // S3.1, layer i, bit b in [5*(4*i + b) +: 5]
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    genvar i, b;

    reg s1_valid, s2_valid;
    reg [6:0] s1_k, s2_k;
    reg [4:0] s1_inv_n0;

    //=============================================================
    //                    Valid & Subcarrier Index
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s1_valid <= 1'b0;
            s2_valid <= 1'b0;
            out_valid <= 1'b0;
            out_k <= 7'd0;
        end
        else begin
            s1_valid <= in_valid;
            s2_valid <= s1_valid;
            out_valid <= s2_valid;
            out_k <= (s2_valid)? s2_k : 7'd0;
        end
    end

    always @(posedge clk) begin
        s1_k <= in_k;
        s2_k <= s1_k;
        s1_inv_n0 <= in_inv_n0;
    end

    //=============================================================
    //                            Lanes
    //=============================================================
    generate
        for(i = 0; i < 4; i = i + 1) begin: layer
            wire [3:0] symbol, gray;

            assign symbol = in_x[4*i +: 4];
            assign gray = symbol ^ {1'b0, symbol[3:1]};

            for(b = 0; b < 4; b = b + 1) begin: lane
                LLR_LANE u_lane (
                    .clk(clk),
                    .rst_n(rst_n),
                    .in_bit(gray[3-b]),
                    .in_ped(in_ped),
                    .in_other(in_other[7*(4*i + b) +: 7]),
                    .s1_inv_n0(s1_inv_n0),
                    .s2_valid(s2_valid),
                    .out_llr(out_llr[5*(4*i + b) +: 5])
                );
            end
        end
    endgenerate

endmodule

// One bit: subtract, multiply, then round, limit and sign
module LLR_LANE (
    input clk,
    input rst_n,
    input in_bit, // of the best answer
    input [6:0] in_ped,
    input [6:0] in_other,
    input [4:0] s1_inv_n0, // one cycle after in_ped and in_other
    input s2_valid,

    output reg [4:0] out_llr
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    reg s1_bit, s2_bit;
    reg [6:0] s1_diff; // U1.6
    reg [11:0] s2_product; // U6.6
    wire [12:0] rounded;
    wire [3:0] size; // U3.1

    //=============================================================
    //                Stages 1 and 2: Subtract, Multiply
    //=============================================================
    always @(posedge clk) begin
        s1_bit <= in_bit;
        s1_diff <= in_other - in_ped;

        s2_bit <= s1_bit;
        s2_product <= s1_diff * s1_inv_n0;
    end

    //=============================================================
    //                 Stage 3: Round, Limit & Sign
    //=============================================================
    // From 1/64 to 1/2: add one half of 32, then drop 5 bits
    assign rounded = s2_product + 13'd16;
    assign size = (|rounded[12:9])? 4'd15 : rounded[8:5];

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) out_llr <= 5'd0;
        else if(!s2_valid) out_llr <= 5'd0;
        else if(s2_bit) out_llr <= 5'd0 - {1'b0, size};
        else out_llr <= {1'b0, size};
    end

endmodule
