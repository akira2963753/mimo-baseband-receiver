/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    QRD.v
* Project:      MIMO Baseband Receiver
* Module:       QRD
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Systolic array of 16 CORDIC PEs. [H | I] enters column by column and leaves as [R | Q^H].
module QRD (
    input clk,
    input rst_n,
    input in_valid, // columns 0 to 3 of H, exactly 2 cycles apart. The next matrix starts at least 16 cycles after this one
    input [7:0] in_k,
    input [35:0] in_h_re, // one column of H, 4 x S2.6, row i at [9*i +: 9]
    input [35:0] in_h_im,

    output reg out_valid, // columns 0 to 7 of [R | Q^H], 2 cycles apart
    output reg [7:0] out_k,
    output reg [2:0] out_col,
    output reg [35:0] out_re, // one column, row i at [9*i +: 9], R in S2.6 (columns 0 to 3), Q^H in S0.8 (columns 4 to 7)
    output reg [35:0] out_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // S5.15: the longest possible column of H is 11.3, and 18.6 inside a PE. 15 fraction bits because the shifts truncate.
    localparam WIDTH = 21;
    localparam ITERATION = 14;
    localparam STAGE_ITERATION = 2;
    localparam LATENCY = 2 + (ITERATION + STAGE_ITERATION - 1) / STAGE_ITERATION; // of one PE

    // Input register
    reg [3:0] count; // cycle inside the matrix
    wire column_valid;
    reg h_valid, h_lead;
    reg [7:0] h_k;
    reg [35:0] h_re, h_im;

    // Array, [i][r] = round i, row r. Only r >= i exists.
    wire [3:0] arrive_valid [0:3]; // row r comes from the input or from the round before
    wire [3:0] arrive_lead [0:3];
    wire signed [WIDTH-1:0] arrive_re [0:3][0:3];
    wire signed [WIDTH-1:0] arrive_im [0:3][0:3];
    wire [3:0] enter_valid [0:3]; // after its delay
    wire [3:0] enter_lead [0:3];
    wire signed [WIDTH-1:0] enter_re [0:3][0:3];
    wire signed [WIDTH-1:0] enter_im [0:3][0:3];
    wire [3:0] real_valid [0:3]; // after make real
    wire [3:0] real_lead [0:3];
    wire signed [WIDTH-1:0] real_data [0:3][0:3];
    wire [3:0] upper_valid [0:3]; // row i on its way to the right, after it has met row r
    wire signed [WIDTH-1:0] upper_data [0:3][0:3];

    // Output
    wire [3:0] row_valid;
    wire [2:0] row_col [0:3];
    wire [35:0] row_re, row_im;
    wire [7:0] row_k;

    //=============================================================
    //              Input Register: H, then Identity
    //=============================================================
    // The identity follows H by itself: columns 4 to 7 are sent in cycles 8, 10, 12 and 14
    assign column_valid = (count == 4'd0)? in_valid : !count[0];

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) count <= 4'd0;
        else if(in_valid || (count != 4'd0)) count <= count + 4'd1;
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            h_valid <= 1'b0;
            h_lead <= 1'b0;
            h_k <= 8'd0;
            h_re <= 36'd0;
            h_im <= 36'd0;
        end
        else begin
            h_valid <= column_valid;
            h_lead <= column_valid && (count == 4'd0);
            if(column_valid && (count == 4'd0)) h_k <= in_k;
            if(column_valid) begin
                h_re <= (count[3])? 36'd64 << (9 * count[2:1]) : in_h_re; // 64 = 1.0 in S2.6
                h_im <= (count[3])? 36'd0 : in_h_im;
            end
        end
    end

    //=============================================================
    //                       Systolic Array
    //=============================================================
    genvar i, r;
    generate
        for(r = 0; r < 4; r = r + 1) begin : INPUT
            assign arrive_valid[0][r] = h_valid;
            assign arrive_lead[0][r] = h_lead;
            assign arrive_re[0][r] = {{3{h_re[9*r+8]}}, h_re[9*r +: 9], 9'd0}; // S2.6 to S5.15
            assign arrive_im[0][r] = {{3{h_im[9*r+8]}}, h_im[9*r +: 9], 9'd0};
        end

        for(i = 0; i < 4; i = i + 1) begin : ROUND
            for(r = i; r < 4; r = r + 1) begin : ROW
                // Row i meets the rows below one after another, so a row waits until it is its turn. In rounds 1 and 2 the
                // rows arrive one PE latency apart, only row i has to wait for the row below it.
                localparam WAIT_INPUT = (r > 1)? (r - 1) * LATENCY : 0;
                localparam WAIT_ROUND = ((r == i) && (i < 3))? LATENCY : 0;

                QRD_DELAY #(
                    .WIDTH(1 + 2 * WIDTH),
                    .CYCLES((i == 0)? WAIT_INPUT : WAIT_ROUND)
                ) u_delay (
                    .clk(clk),
                    .rst_n(rst_n),
                    .in_valid(arrive_valid[i][r]),
                    .in_data({arrive_lead[i][r], arrive_re[i][r], arrive_im[i][r]}),
                    .out_valid(enter_valid[i][r]),
                    .out_data({enter_lead[i][r], enter_re[i][r], enter_im[i][r]})
                );

                QRD_MAKE_REAL #(
                    .WIDTH(WIDTH),
                    .ITERATION(ITERATION),
                    .STAGE_ITERATION(STAGE_ITERATION)
                ) u_make_real (
                    .clk(clk),
                    .rst_n(rst_n),
                    .in_valid(enter_valid[i][r]),
                    .in_lead(enter_lead[i][r]),
                    .in_re(enter_re[i][r]),
                    .in_im(enter_im[i][r]),
                    .out_valid(real_valid[i][r]),
                    .out_lead(real_lead[i][r]),
                    .out_data(real_data[i][r])
                );

                if(r == i) begin : DIAGONAL
                    assign upper_valid[i][r] = real_valid[i][r];
                    assign upper_data[i][r] = real_data[i][r];
                end
                else begin : BELOW
                    QRD_MAKE_ZERO #(
                        .WIDTH(WIDTH),
                        .ITERATION(ITERATION),
                        .STAGE_ITERATION(STAGE_ITERATION)
                    ) u_make_zero (
                        .clk(clk),
                        .rst_n(rst_n),
                        .in_valid(real_valid[i][r]),
                        .in_lead(real_lead[i][r]),
                        .in_upper(upper_data[i][r-1]),
                        .in_lower(real_data[i][r]),
                        .upper_valid(upper_valid[i][r]),
                        .upper_data(upper_data[i][r]),
                        .lower_valid(arrive_valid[i+1][r]),
                        .lower_lead(arrive_lead[i+1][r]),
                        .lower_re(arrive_re[i+1][r]),
                        .lower_im(arrive_im[i+1][r])
                    );
                end
            end
        end
    endgenerate

    //=============================================================
    //                  Round and Align the Rows
    //=============================================================
    // Row r leaves the array 4, 6, 8 and 9 PE latencies after the input, plus 1 cycle each time re and im were joined
    generate
        for(r = 0; r < 4; r = r + 1) begin : OUTPUT
            localparam LEAVE = (r == 3)? 9 * LATENCY + 3 : (4 + 2 * r) * LATENCY + r;

            QRD_OUTPUT #(
                .CYCLES(9 * LATENCY + 3 - LEAVE)
            ) u_output (
                .clk(clk),
                .rst_n(rst_n),
                .in_valid(upper_valid[r][3]),
                .in_data(upper_data[r][3]),
                .out_valid(row_valid[r]),
                .out_col(row_col[r]),
                .out_re(row_re[9*r +: 9]),
                .out_im(row_im[9*r +: 9])
            );
        end
    endgenerate

    QRD_DELAY #(
        .WIDTH(8),
        .CYCLES(9 * LATENCY + 4) // row 3 leaves at 9 x LATENCY + 3, its im 1 cycle later
    ) u_delay_k (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(h_valid),
        .in_data(h_k),
        .out_valid(),
        .out_data(row_k)
    );

    //=============================================================
    //                       Output Register
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_k <= 8'd0;
            out_col <= 3'd0;
            out_re <= 36'd0;
            out_im <= 36'd0;
        end
        else begin
            out_valid <= row_valid[3];
            out_k <= (row_valid[3])? row_k : 8'd0;
            out_col <= (row_valid[3])? row_col[3] : 3'd0;
            out_re <= (row_valid[3])? row_re : 36'd0;
            out_im <= (row_valid[3])? row_im : 36'd0;
        end
    end

endmodule

// Turns (re, im) of one row until the leading value of the row is real. The result leaves in 2 cycles: re, then im.
module QRD_MAKE_REAL #(
    parameter WIDTH = 21,
    parameter ITERATION = 14,
    parameter STAGE_ITERATION = 2
) (
    input clk,
    input rst_n,
    input in_valid,
    input in_lead, // this column decides the angle
    input signed [WIDTH-1:0] in_re,
    input signed [WIDTH-1:0] in_im,

    output out_valid, // 2 cycles per column
    output out_lead, // only in the re cycle
    output signed [WIDTH-1:0] out_data
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    wire pe_valid;
    wire signed [WIDTH-1:0] pe_re, pe_im;
    reg im_cycle;

    //=============================================================
    //                          CORDIC PE
    //=============================================================
    CORDIC_PE #(
        .WIDTH(WIDTH),
        .ITERATION(ITERATION),
        .STAGE_ITERATION(STAGE_ITERATION)
    ) u_pe (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_vectoring(in_lead),
        .in_x(in_re),
        .in_y(in_im),
        .out_valid(pe_valid),
        .out_vectoring(out_lead),
        .out_x(pe_re),
        .out_y(pe_im)
    );

    //=============================================================
    //                      Send re, then im
    //=============================================================
    // Columns are at least 2 cycles apart, so the PE still holds im in the second cycle
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) im_cycle <= 1'b0;
        else im_cycle <= pe_valid;
    end

    assign out_valid = pe_valid || im_cycle;
    assign out_data = (im_cycle)? pe_im : pe_re;

endmodule

// Turns two rows until the leading value of the lower row is 0. One PE does re first, then im by the same angle.
module QRD_MAKE_ZERO #(
    parameter WIDTH = 21,
    parameter ITERATION = 14,
    parameter STAGE_ITERATION = 2
) (
    input clk,
    input rst_n,
    input in_valid, // 2 cycles per column: re, then im
    input in_lead, // this column decides the angle, only in the re cycle
    input signed [WIDTH-1:0] in_upper,
    input signed [WIDTH-1:0] in_lower,

    output upper_valid, // 2 cycles per column: re, then im
    output signed [WIDTH-1:0] upper_data,
    output lower_valid, // 1 cycle per column
    output lower_lead, // this column decides the angle of the next round
    output reg signed [WIDTH-1:0] lower_re,
    output signed [WIDTH-1:0] lower_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    wire pe_lead;
    wire signed [WIDTH-1:0] pe_lower;
    reg im_cycle;
    reg [1:0] lead_shift; // [0]: this column, [1]: the column before

    //=============================================================
    //                          CORDIC PE
    //=============================================================
    CORDIC_PE #(
        .WIDTH(WIDTH),
        .ITERATION(ITERATION),
        .STAGE_ITERATION(STAGE_ITERATION)
    ) u_pe (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_vectoring(in_lead),
        .in_x(in_upper),
        .in_y(in_lower),
        .out_valid(upper_valid),
        .out_vectoring(pe_lead),
        .out_x(upper_data),
        .out_y(pe_lower)
    );

    //=============================================================
    //                  Lower Row: Join re and im
    //=============================================================
    // make real of the next round needs re and im in the same cycle
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            im_cycle <= 1'b0;
            lead_shift <= 2'b00;
            lower_re <= {WIDTH{1'b0}};
        end
        else begin
            im_cycle <= upper_valid && !im_cycle;
            if(upper_valid && !im_cycle) begin
                lead_shift <= {lead_shift[0], pe_lead};
                lower_re <= pe_lower;
            end
        end
    end

    assign lower_valid = im_cycle;
    assign lower_lead = im_cycle && lead_shift[1]; // the next round is led by the next column
    assign lower_im = pe_lower;

endmodule

// Turns the arrow (x, y). Vectoring: until y = 0, and the turning directions are kept. Rotation: by the kept directions.
module CORDIC_PE #(
    parameter WIDTH = 21,
    parameter ITERATION = 14,
    parameter STAGE_ITERATION = 2 // iterations between two registers, latency = 2 + ceil(ITERATION / STAGE_ITERATION)
) (
    input clk,
    input rst_n,
    input in_valid,
    input in_vectoring, // 1: vectoring, 0: rotation
    input signed [WIDTH-1:0] in_x,
    input signed [WIDTH-1:0] in_y,

    output reg out_valid,
    output reg out_vectoring,
    output reg signed [WIDTH-1:0] out_x, // keeps its value until the next valid one
    output reg signed [WIDTH-1:0] out_y
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam signed [16:0] GAIN_INVERSE = 17'sd39797; // 0.60725 x 2^16, the iterations make the arrow 1.647 times longer

    // Input stage
    reg flip_hold;
    wire flip;
    reg first_valid, first_vectoring;
    reg signed [WIDTH-1:0] first_x, first_y;

    // Iterations, index j is the input of iteration j
    wire [ITERATION:0] valid, vectoring;
    wire signed [WIDTH-1:0] x [0:ITERATION];
    wire signed [WIDTH-1:0] y [0:ITERATION];

    // Output stage
    wire signed [WIDTH+16:0] scale_x, scale_y;

    //=============================================================
    //                 Input Stage: Flip to x >= 0
    //=============================================================
    // The iterations reach 99 degrees at most, so an arrow that points to the left is turned by 180 degrees first
    assign flip = (in_vectoring)? in_x[WIDTH-1] : flip_hold;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) flip_hold <= 1'b0;
        else if(in_valid && in_vectoring) flip_hold <= in_x[WIDTH-1];
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            first_valid <= 1'b0;
            first_vectoring <= 1'b0;
            first_x <= {WIDTH{1'b0}};
            first_y <= {WIDTH{1'b0}};
        end
        else begin
            first_valid <= in_valid;
            first_vectoring <= in_valid && in_vectoring;
            if(in_valid) begin
                first_x <= (flip)? -in_x : in_x;
                first_y <= (flip)? -in_y : in_y;
            end
        end
    end

    assign valid[0] = first_valid;
    assign vectoring[0] = first_vectoring;
    assign x[0] = first_x;
    assign y[0] = first_y;

    //=============================================================
    //                         Iterations
    //=============================================================
    genvar j;
    generate
        for(j = 0; j < ITERATION; j = j + 1) begin : ITERATE
            reg clockwise_hold;
            wire clockwise;
            wire signed [WIDTH-1:0] turn_x, turn_y;

            assign clockwise = (vectoring[j])? !y[j][WIDTH-1] : clockwise_hold;
            assign turn_x = (clockwise)? x[j] + (y[j] >>> j) : x[j] - (y[j] >>> j);
            assign turn_y = (clockwise)? y[j] - (x[j] >>> j) : y[j] + (x[j] >>> j);

            always @(posedge clk or negedge rst_n) begin
                if(!rst_n) clockwise_hold <= 1'b0;
                else if(vectoring[j]) clockwise_hold <= clockwise;
            end

            if(((j + 1) % STAGE_ITERATION == 0) || (j == ITERATION - 1)) begin : REGISTER
                reg stage_valid, stage_vectoring;
                reg signed [WIDTH-1:0] stage_x, stage_y;

                always @(posedge clk or negedge rst_n) begin
                    if(!rst_n) begin
                        stage_valid <= 1'b0;
                        stage_vectoring <= 1'b0;
                        stage_x <= {WIDTH{1'b0}};
                        stage_y <= {WIDTH{1'b0}};
                    end
                    else begin
                        stage_valid <= valid[j];
                        stage_vectoring <= vectoring[j];
                        if(valid[j]) begin
                            stage_x <= turn_x;
                            stage_y <= turn_y;
                        end
                    end
                end

                assign valid[j+1] = stage_valid;
                assign vectoring[j+1] = stage_vectoring;
                assign x[j+1] = stage_x;
                assign y[j+1] = stage_y;
            end
            else begin : WIRE
                assign valid[j+1] = valid[j];
                assign vectoring[j+1] = vectoring[j];
                assign x[j+1] = turn_x;
                assign y[j+1] = turn_y;
            end
        end
    endgenerate

    //=============================================================
    //                Output Stage: Scale and Round
    //=============================================================
    assign scale_x = x[ITERATION] * GAIN_INVERSE + 17'sd32768;
    assign scale_y = y[ITERATION] * GAIN_INVERSE + 17'sd32768;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_vectoring <= 1'b0;
            out_x <= {WIDTH{1'b0}};
            out_y <= {WIDTH{1'b0}};
        end
        else begin
            out_valid <= valid[ITERATION];
            out_vectoring <= vectoring[ITERATION];
            if(valid[ITERATION]) begin
                out_x <= scale_x[WIDTH+15:16];
                out_y <= (vectoring[ITERATION])? {WIDTH{1'b0}} : scale_y[WIDTH+15:16]; // drops the tiny rest, so R has true zeros
            end
        end
    end

endmodule

// Delays the data by CYCLES. Valid data are at least 2 cycles apart, so one data register covers 2 cycles.
module QRD_DELAY #(
    parameter WIDTH = 42,
    parameter CYCLES = 9 // 0: only wires
) (
    input clk,
    input rst_n,
    input in_valid,
    input [WIDTH-1:0] in_data,

    output out_valid,
    output [WIDTH-1:0] out_data
);

    genvar j;
    generate
        if(CYCLES == 0) begin : WIRE
            assign out_valid = in_valid;
            assign out_data = in_data;
        end
        else begin : SHIFT
            localparam DEPTH = (CYCLES + 1) / 2;

            reg [CYCLES:1] valid_shift;
            wire [CYCLES:0] valid; // [n]: in_valid of n cycles ago
            wire [WIDTH-1:0] data [0:DEPTH];

            assign valid = {valid_shift, in_valid};
            assign data[0] = in_data;

            always @(posedge clk or negedge rst_n) begin
                if(!rst_n) valid_shift <= {CYCLES{1'b0}};
                else valid_shift <= valid[CYCLES-1:0];
            end

            for(j = 0; j < DEPTH; j = j + 1) begin : WORD
                reg [WIDTH-1:0] word;

                always @(posedge clk or negedge rst_n) begin
                    if(!rst_n) word <= {WIDTH{1'b0}};
                    else if(valid[2*j]) word <= data[j];
                end

                assign data[j+1] = word;
            end

            assign out_valid = valid[CYCLES];
            assign out_data = data[DEPTH];
        end
    endgenerate

endmodule

// Rounds one row of [R | Q^H] to the output formats and delays it until the last row is ready.
module QRD_OUTPUT #(
    parameter CYCLES = 0
) (
    input clk,
    input rst_n,
    input in_valid, // 2 cycles per column: re, then im
    input signed [20:0] in_data, // S5.15

    output out_valid, // 1 cycle per column
    output [2:0] out_col,
    output [8:0] out_re, // S2.6 in columns 0 to 3 (R), S0.8 in columns 4 to 7 (Q^H)
    output [8:0] out_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    reg [3:0] count; // {column, im cycle}, a matrix is 16 valid cycles
    wire signed [22:0] align_data;
    wire signed [22:0] round_data;
    wire [8:0] limit_data;
    reg [8:0] re;

    //=============================================================
    //                       Round and Limit
    //=============================================================
    // Q^H keeps 2 more fraction bits than R. Moved up by 2 bits, both drop the same 9 bits, and 256 rounds to the nearest.
    assign align_data = (count[3])? (in_data <<< 2) : in_data;
    assign round_data = (align_data + 23'sd256) >>> 9;
    assign limit_data = (round_data > 23'sd255)? 9'h0FF : (round_data < -23'sd256)? 9'h100 : round_data[8:0];

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            count <= 4'd0;
            re <= 9'd0;
        end
        else if(in_valid) begin
            count <= count + 4'd1;
            if(!count[0]) re <= limit_data;
        end
    end

    //=============================================================
    //                    Wait for the Last Row
    //=============================================================
    QRD_DELAY #(
        .WIDTH(21),
        .CYCLES(CYCLES)
    ) u_delay (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid && count[0]),
        .in_data({count[3:1], re, limit_data}),
        .out_valid(out_valid),
        .out_data({out_col, out_re, out_im})
    );

endmodule
