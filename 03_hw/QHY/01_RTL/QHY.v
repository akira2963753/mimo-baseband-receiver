/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    QHY.v
* Project:      MIMO Baseband Receiver
* Module:       QHY
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Q^H times y with one complex multiplier. Column j of Q^H is multiplied by y of RX antenna j, one row per cycle, and the
// four columns are added up. Everything before the output is exact, the only rounding is at the output.
module QHY (
    input clk,
    input rst_n,
    input in_valid, // columns 0 to 3 in this order, at least 4 cycles apart
    input [1:0] in_col,
    input [6:0] in_k,
    input [35:0] in_qh_re, // one column of Q^H, 4 x S0.8, row i at [9*i +: 9]
    input [35:0] in_qh_im,
    input [35:0] in_y_re, // 4 x S3.5, RX antenna i at [9*i +: 9], the same for the four columns
    input [35:0] in_y_im,

    output reg out_valid,
    output reg [6:0] out_k,
    output reg [39:0] out_y_re, // 4 x S3.6, layer i at [10*i +: 10]
    output reg [39:0] out_y_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    integer i;

    // Stage 1: one column, the row that is multiplied is in the lowest 9 bits
    reg s1_valid;
    reg [1:0] s1_row;
    reg [1:0] s1_col;
    reg [6:0] s1_k;
    reg [35:0] s1_qh_re, s1_qh_im;
    reg signed [8:0] s1_y_re, s1_y_im;
    wire signed [8:0] s1_row_re, s1_row_im;

    // Stage 2: products
    reg s2_valid, s2_first, s2_last, s2_end;
    reg [6:0] s2_k;
    reg signed [17:0] s2_re_re, s2_im_im, s2_re_im, s2_im_re; // S4.13

    // Stage 3: complex product
    reg s3_valid, s3_first, s3_last, s3_end;
    reg [6:0] s3_k;
    reg signed [18:0] s3_re, s3_im; // S5.13

    // Stage 4: sums of the four rows, they take turns in sum[0]
    reg s4_last, s4_end;
    reg [6:0] s4_k;
    reg signed [20:0] sum_re [0:3]; // S7.13
    reg signed [20:0] sum_im [0:3];
    wire signed [20:0] base_re, base_im;

    // Output
    wire [9:0] result_re, result_im;
    reg [29:0] done_re, done_im; // rows 0 to 2, they wait for row 3

    // S7.13 to S3.6, limited to the range of the output
    function [9:0] round;
        input signed [20:0] value;
        reg signed [21:0] rounded;
        begin
            rounded = value + 22'sd64;
            if(rounded[21:16] == {6{rounded[21]}}) round = rounded[16:7];
            else round = {rounded[21], {9{~rounded[21]}}};
        end
    endfunction

    //=============================================================
    //                       Stage 1: Column
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s1_valid <= 1'b0;
            s1_row <= 2'd0;
        end
        else if(in_valid) begin
            s1_valid <= 1'b1;
            s1_row <= 2'd0;
        end
        else begin
            s1_valid <= s1_valid & (s1_row != 2'd3);
            s1_row <= s1_row + 2'd1;
        end
    end

    always @(posedge clk) begin
        if(in_valid) begin
            s1_col <= in_col;
            s1_k <= in_k;
            s1_qh_re <= in_qh_re;
            s1_qh_im <= in_qh_im;
            s1_y_re <= in_y_re[9*in_col +: 9];
            s1_y_im <= in_y_im[9*in_col +: 9];
        end
        else begin
            s1_qh_re <= {9'd0, s1_qh_re[35:9]};
            s1_qh_im <= {9'd0, s1_qh_im[35:9]};
        end
    end

    assign s1_row_re = s1_qh_re[8:0];
    assign s1_row_im = s1_qh_im[8:0];

    //=============================================================
    //              Stages 2 and 3: Complex Multiplier
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s2_valid <= 1'b0;
            s2_end <= 1'b0;
            s3_valid <= 1'b0;
            s3_end <= 1'b0;
            s4_end <= 1'b0;
        end
        else begin
            s2_valid <= s1_valid;
            s2_end <= s1_valid & (s1_col == 2'd3) & (s1_row == 2'd3);
            s3_valid <= s2_valid;
            s3_end <= s2_end;
            s4_end <= s3_end;
        end
    end

    always @(posedge clk) begin
        s2_first <= (s1_col == 2'd0);
        s2_last <= s1_valid & (s1_col == 2'd3);
        s2_k <= s1_k;
        s2_re_re <= s1_row_re * s1_y_re;
        s2_im_im <= s1_row_im * s1_y_im;
        s2_re_im <= s1_row_re * s1_y_im;
        s2_im_re <= s1_row_im * s1_y_re;

        s3_first <= s2_first;
        s3_last <= s2_last;
        s3_k <= s2_k;
        s3_re <= s2_re_re - s2_im_im;
        s3_im <= s2_re_im + s2_im_re;

        s4_last <= s3_last;
        s4_k <= s3_k;
    end

    //=============================================================
    //                        Stage 4: Sums
    //=============================================================
    // After four rows, the sum of the same row in the last column is back in sum[3]
    assign base_re = (s3_first)? 21'sd0 : sum_re[3];
    assign base_im = (s3_first)? 21'sd0 : sum_im[3];

    always @(posedge clk) begin
        if(s3_valid) begin
            sum_re[0] <= base_re + s3_re;
            sum_im[0] <= base_im + s3_im;
            for(i = 1; i < 4; i = i + 1) begin
                sum_re[i] <= sum_re[i-1];
                sum_im[i] <= sum_im[i-1];
            end
        end
    end

    //=============================================================
    //                           Output
    //=============================================================
    assign result_re = round(sum_re[0]);
    assign result_im = round(sum_im[0]);

    always @(posedge clk) begin
        if(s4_last) begin
            done_re <= {result_re, done_re[29:10]};
            done_im <= {result_im, done_im[29:10]};
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_k <= 7'd0;
            out_y_re <= 40'd0;
            out_y_im <= 40'd0;
        end
        else if(s4_end) begin
            out_valid <= 1'b1;
            out_k <= s4_k;
            out_y_re <= {result_re, done_re};
            out_y_im <= {result_im, done_im};
        end
        else begin
            out_valid <= 1'b0;
            out_k <= 7'd0;
            out_y_re <= 40'd0;
            out_y_im <= 40'd0;
        end
    end

endmodule
