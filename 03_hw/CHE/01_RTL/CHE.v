/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    CHE.v
* Project:      MIMO Baseband Receiver
* Module:       CHE
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// The 4 RX antennas share one datapath and take turns, antenna 0 first. Everything before stage 4 is exact, the only
// rounding is at the output.
module CHE (
    input clk,
    input rst_n,
    input in_valid, // at least 5 cycles apart
    input [1:0] in_tx,
    input [7:0] in_k,
    input [35:0] in_y_re, // 4 x S3.5, RX antenna i at [9*i +: 9]
    input [35:0] in_y_im,

    output reg out_valid, // at least 4 cycles apart
    output reg [1:0] out_tx,
    output reg [7:0] out_k,
    output reg [35:0] out_h_re, // 4 x S2.6, RX antenna i at [9*i +: 9]
    output reg [35:0] out_h_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam LAST_K = 8'd254;
    integer i;

    // Stage 0
    wire in_pilot;
    reg y_valid;
    reg [1:0] y_ant; // antenna in the lowest 9 bits of y_re and y_im
    reg [1:0] y_tx;
    reg [7:0] y_k;
    reg [35:0] y_re, y_im;

    // Stage 1
    wire signed [8:0] ant_re, ant_im;
    wire signed [10:0] ant_re_x3, ant_im_x3;
    reg [3:0] flush_cnt;
    wire flush, shift_en;
    reg signed [10:0] pilot_re [0:8]; // S5.5, [0] is the newest, |y| x (1 + 3) < 32
    reg signed [10:0] pilot_im [0:8];
    reg s1_valid;
    reg [1:0] s1_ant;
    reg [1:0] s1_tx;
    reg [7:0] s1_k; // subcarrier of the middle pilot

    // Stage 2
    wire s1_edge;
    wire signed [12:0] sum_re, sum_im;
    reg signed [12:0] smooth_re [0:4]; // S5.7, the weights 1 2 1 add up to 4
    reg signed [12:0] smooth_im [0:4];
    reg s2_valid;
    reg [2:0] s2_cnt; // [2]: 0 for the odd subcarrier, 1 for the even one, [1:0]: antenna
    reg [1:0] s2_tx;
    reg [7:0] s2_k;

    // Stage 3
    reg signed [13:0] interp_re, interp_im; // S5.8
    reg s3_valid;
    reg [1:0] s3_ant;
    reg [1:0] s3_tx;
    reg [7:0] s3_k;

    // Stage 4
    wire signed [21:0] scale_re, scale_im;
    wire out_en;
    reg [26:0] collect_re, collect_im; // antennas 0 to 2, they wait for antenna 3

    //=============================================================
    //                   Stage 0: Input Register
    //=============================================================
    assign in_pilot = in_valid && !in_k[0]; // odd k carries no pilot, so its y never enters

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            y_valid <= 1'b0;
            y_ant <= 2'd0;
            y_tx <= 2'd0;
            y_k <= 8'd0;
        end
        else if(in_pilot) begin
            y_valid <= 1'b1;
            y_ant <= 2'd0;
            y_tx <= in_tx;
            y_k <= in_k;
        end
        else if(y_valid) begin
            y_valid <= (y_ant != 2'd3);
            y_ant <= y_ant + 2'd1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            y_re <= 36'd0;
            y_im <= 36'd0;
        end
        else if(in_pilot) begin
            y_re <= in_y_re;
            y_im <= in_y_im;
        end
        else if(y_valid) begin
            y_re <= y_re >> 9;
            y_im <= y_im >> 9;
        end
    end

    //=============================================================
    //                    Stage 1: Remove Pilot
    //=============================================================
    // k mod 4 = 0: X = 1 - 3j -> Y(1 + 3j) = (yr - 3yi) + j(3yr + yi)
    // k mod 4 = 2: X = 3 - j  -> Y(3 + j)  = (3yr - yi) + j(yr + 3yi)
    // The factor sqrt(0.8) / 8 follows in stage 4
    assign ant_re = y_re[8:0];
    assign ant_im = y_im[8:0];
    assign ant_re_x3 = (ant_re <<< 1) + ant_re;
    assign ant_im_x3 = (ant_im <<< 1) + ant_im;

    // s(254) has no pilot on its right side. The flush stands for it, 8 cycles after k = 254 because every pilot gives
    // 2 outputs of 4 cycles. It cannot wait for k = 255, which may come much later.
    assign flush = (flush_cnt != 4'd0) && (flush_cnt <= 4'd4);
    assign shift_en = y_valid || flush;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) flush_cnt <= 4'd0;
        else if(y_valid && (y_k == LAST_K) && (y_ant == 2'd0)) flush_cnt <= 4'd11;
        else if(flush_cnt != 4'd0) flush_cnt <= flush_cnt - 4'd1;
    end

    // One antenna per cycle, so the same antenna of the pilot before is 4 places further
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            for(i = 0; i < 9; i = i + 1) begin
                pilot_re[i] <= 11'sd0;
                pilot_im[i] <= 11'sd0;
            end
        end
        else if(shift_en) begin
            pilot_re[0] <= (y_k[1])? ant_re_x3 - ant_im : ant_re - ant_im_x3;
            pilot_im[0] <= (y_k[1])? ant_re + ant_im_x3 : ant_re_x3 + ant_im;
            for(i = 1; i < 9; i = i + 1) begin
                pilot_re[i] <= pilot_re[i - 1];
                pilot_im[i] <= pilot_im[i - 1];
            end
        end
    end

    // Pilot 0 gives no output yet, so it may share cycles with the flush of the symbol before
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s1_valid <= 1'b0;
            s1_ant <= 2'd0;
            s1_tx <= 2'd0;
            s1_k <= 8'd0;
        end
        else begin
            if(flush) begin
                s1_valid <= 1'b1;
                s1_ant <= 2'd0 - flush_cnt[1:0]; // 4, 3, 2, 1 -> 0, 1, 2, 3
                s1_k <= LAST_K;
            end
            else if(y_valid && (y_k != 8'd0)) begin
                s1_valid <= 1'b1;
                s1_ant <= y_ant;
                s1_tx <= y_tx;
                s1_k <= y_k - 8'd2;
            end
            else s1_valid <= 1'b0;
        end
    end

    //=============================================================
    //                       Stage 2: Smooth
    //=============================================================
    // The first and the last pilot have only one neighbour, they stay as they are (x 4 to keep the scale)
    assign s1_edge = (s1_k == 8'd0) || (s1_k == LAST_K);
    assign sum_re = (s1_edge)? (pilot_re[4] <<< 2) : pilot_re[0] + (pilot_re[4] <<< 1) + pilot_re[8];
    assign sum_im = (s1_edge)? (pilot_im[4] <<< 2) : pilot_im[0] + (pilot_im[4] <<< 1) + pilot_im[8];

    // Counts 0 to 3 while the 4 new values come in, then 4 to 7 on its own
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s2_valid <= 1'b0;
            s2_cnt <= 3'd0;
            s2_tx <= 2'd0;
            s2_k <= 8'd0;
        end
        else if(s1_valid) begin
            s2_valid <= 1'b1;
            s2_cnt <= {1'b0, s1_ant};
            s2_tx <= s1_tx;
            s2_k <= s1_k;
        end
        else if(s2_valid) begin
            s2_valid <= (s2_cnt != 3'd7);
            s2_cnt <= s2_cnt + 3'd1;
        end
    end

    // The 4 new values go around once: [4] is s(k - 2) in the first pass and s(k) in the second. After that they are
    // back in [0] to [3], ready for the next pilot.
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            for(i = 0; i < 5; i = i + 1) begin
                smooth_re[i] <= 13'sd0;
                smooth_im[i] <= 13'sd0;
            end
        end
        else if(s1_valid || (s2_valid && (s2_cnt != 3'd7))) begin
            smooth_re[0] <= (s1_valid)? sum_re : smooth_re[3];
            smooth_im[0] <= (s1_valid)? sum_im : smooth_im[3];
            for(i = 1; i < 5; i = i + 1) begin
                smooth_re[i] <= smooth_re[i - 1];
                smooth_im[i] <= smooth_im[i - 1];
            end
        end
    end

    //=============================================================
    //                    Stage 3: Interpolate
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            interp_re <= 14'sd0;
            interp_im <= 14'sd0;
        end
        else if(s2_valid) begin
            interp_re <= smooth_re[4] + ((s2_cnt[2])? smooth_re[4] : smooth_re[0]);
            interp_im <= smooth_im[4] + ((s2_cnt[2])? smooth_im[4] : smooth_im[0]);
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            s3_valid <= 1'b0;
            s3_ant <= 2'd0;
            s3_tx <= 2'd0;
            s3_k <= 8'd0;
        end
        else begin
            s3_valid <= s2_valid && (s2_cnt[2] || (s2_k != 8'd0)); // no subcarrier before k = 0
            s3_ant <= s2_cnt[1:0];
            s3_tx <= s2_tx;
            s3_k <= (s2_cnt[2])? s2_k : s2_k - 8'd1;
        end
    end

    //=============================================================
    //                  Stage 4: Scale and Round
    //=============================================================
    // sqrt(0.8) / 8 = 0.1118 = 229 / 2048, 229 = 256 - 32 + 4 + 1. S5.8 to S2.6 drops 2 more bits, 13 in total, and
    // 4096 rounds to the nearest. |interp| <= 8192 gives |h| <= 229 < 256, so the output cannot overflow.
    assign scale_re = (interp_re <<< 8) - (interp_re <<< 5) + (interp_re <<< 2) + interp_re + 22'sd4096;
    assign scale_im = (interp_im <<< 8) - (interp_im <<< 5) + (interp_im <<< 2) + interp_im + 22'sd4096;
    assign out_en = s3_valid && (s3_ant == 2'd3);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            collect_re <= 27'd0;
            collect_im <= 27'd0;
        end
        else if(s3_valid) begin
            collect_re <= {scale_re[21:13], collect_re[26:9]};
            collect_im <= {scale_im[21:13], collect_im[26:9]};
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_tx <= 2'd0;
            out_k <= 8'd0;
            out_h_re <= 36'd0;
            out_h_im <= 36'd0;
        end
        else begin
            out_valid <= out_en;
            out_tx <= (out_en)? s3_tx : 2'd0;
            out_k <= (out_en)? s3_k : 8'd0;
            out_h_re <= (out_en)? {scale_re[21:13], collect_re} : 36'd0;
            out_h_im <= (out_en)? {scale_im[21:13], collect_im} : 36'd0;
        end
    end

endmodule
