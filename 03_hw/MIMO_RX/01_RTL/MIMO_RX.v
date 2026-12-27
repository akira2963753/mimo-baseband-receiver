/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    MIMO_RX.v
* Project:      MIMO Baseband Receiver
* Module:       MIMO_RX
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Receiver from the output of the FFT to the information bits. The pilots go through CHE, the H memory and QRD, once per
// frame. The data go through two lanes, lane 0 for even k and lane 1 for odd k.
//
// The three clocks come from one source and their rising edges are aligned, so the paths between them need no synchronizer.
module MIMO_RX (
    input clk, // 400 MHz, for in_*
    input clk_2x, // 800 MHz
    input clk_4x, // 1.6 GHz, for out_*
    input rst_n, // can be released at any time, the first in_valid comes at least 4 cycles of clk later
    input in_start, // first y of a frame
    input in_valid, // at least 5 cycles apart
    input [7:0] in_k,
    input [35:0] in_y_re, // 4 x S3.5, RX antenna i at [9*i +: 9]
    input [35:0] in_y_im,
    input [6:0] in_margin, // U1.6, 2 sigma2, read with the first y of the data
    input [4:0] in_inv_n0, // U5.0, 1 / sigma2, read at the same time

    output [1:0] out_valid, // one bit per lane, the lanes do not wait for each other
    output [3:0] out_cw, // lane n at [2*n +: 2]
    output [53:0] out_bits, // lane n at [27*n +: 27]
    output [1:0] out_ok
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam [4:0] FIRST_DATA_SYMBOL = 5'd4;
    localparam [4:0] LAST_SYMBOL = 5'd19;
    localparam [7:0] LAST_K = 8'd254;
    localparam [7:0] DATA_NUM = 8'd244; // subcarriers that carry data

    genvar b, n;

    // Reset synchronizer
    reg [1:0] reset_sync;
    wire sync_rst_n;

    // Input control
    reg active; // between in_start and the last y of the frame
    reg [4:0] symbol;
    wire [4:0] in_symbol;
    wire in_pilot, in_data;
    reg [6:0] margin;
    reg [4:0] inv_n0;

    // Channel estimator
    wire che_valid;
    wire [1:0] che_tx;
    wire [7:0] che_k;
    wire [35:0] che_h_re, che_h_im;

    // H memory, one column of H per word
    reg wait_valid; // a column that waits for the port
    reg [1:0] wait_tx;
    reg [7:0] wait_k;
    reg [71:0] wait_h;
    wire h_read, h_write;
    wire [9:0] h_addr;
    wire [89:0] h_rdata [0:1];

    // QRD control
    reg [7:0] complete_num; // matrices with all 4 columns in the memory
    reg [2:0] read_cnt;
    reg [7:0] read_k;
    wire read_start;
    reg h_valid, h_bank;
    reg [7:0] h_k;
    reg clk_toggle, clk_toggle_2x;
    wire second_half; // of a cycle of clk

    // QRD
    wire qrd_valid;
    wire [7:0] qrd_k;
    wire [2:0] qrd_col;
    wire [35:0] qrd_re, qrd_im;

    // Hold register
    reg [1:0] hold_cnt;
    wire hold_valid;
    reg [7:0] hold_k;
    reg [2:0] hold_col;
    reg [35:0] hold_re, hold_im;

    // Write into the Q^H and R memories of the lanes
    wire q_write, r_write;
    wire [2:0] r_word;
    reg [35:0] r_left; // values of R that do not fit into the word of their column
    reg [35:0] r_wdata;

    //=============================================================
    //                     Reset Synchronizer
    //=============================================================
    // The reset starts without a clock but ends right after a rising edge of clk, which is an edge of all three clocks. So
    // the order in which the clocks start is always the same, and the release has a whole cycle of clk_4x to reach the
    // flip-flops.
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) reset_sync <= 2'b00;
        else reset_sync <= {reset_sync[0], 1'b1};
    end

    assign sync_rst_n = reset_sync[1];

    //=============================================================
    //                        Input Control
    //=============================================================
    assign in_symbol = (in_start)? 5'd0 : symbol;
    assign in_pilot = in_valid & (in_start | active) & (in_symbol < FIRST_DATA_SYMBOL);
    assign in_data = in_valid & ~in_start & active & (symbol >= FIRST_DATA_SYMBOL) & (in_k < DATA_NUM);

    always @(posedge clk or negedge sync_rst_n) begin
        if(!sync_rst_n) begin
            active <= 1'b0;
            symbol <= 5'd0;
        end
        else if(in_valid && in_start) begin
            active <= 1'b1;
            symbol <= 5'd0;
        end
        else if(in_valid && in_k == 8'd255) begin
            active <= active & (symbol != LAST_SYMBOL);
            symbol <= symbol + 5'd1;
        end
    end

    // The last vector of the frame before has left the lanes long before the first data of this frame
    always @(posedge clk or negedge sync_rst_n) begin
        if(!sync_rst_n) begin
            margin <= 7'd0;
            inv_n0 <= 5'd0;
        end
        else if(in_data && symbol == FIRST_DATA_SYMBOL && in_k == 8'd0) begin
            margin <= in_margin;
            inv_n0 <= in_inv_n0;
        end
    end

    //=============================================================
    //                      Channel Estimator
    //=============================================================
    CHE u_che (
        .clk(clk),
        .rst_n(sync_rst_n),
        .in_valid(in_pilot),
        .in_tx(in_symbol[1:0]),
        .in_k(in_k),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .out_valid(che_valid),
        .out_tx(che_tx),
        .out_k(che_k),
        .out_h_re(che_h_re),
        .out_h_im(che_h_im)
    );

    //=============================================================
    //                          H Memory
    //=============================================================
    // One port, and a read goes first. A matrix is read in 4 cycles and none starts while a column waits, so the column is
    // written before CHE sends the next one, 4 cycles later.
    assign h_write = wait_valid & ~h_read;
    assign h_addr = (h_read)? {read_k, read_cnt[1:0]} : {wait_k, wait_tx};

    always @(posedge clk or negedge sync_rst_n) begin
        if(!sync_rst_n) wait_valid <= 1'b0;
        else if(che_valid) wait_valid <= 1'b1;
        else if(h_write) wait_valid <= 1'b0;
    end

    always @(posedge clk) begin
        if(che_valid) begin
            wait_tx <= che_tx;
            wait_k <= che_k;
            wait_h <= {che_h_im, che_h_re};
        end
    end

    generate
        for(b = 0; b < 2; b = b + 1) begin: h_memory
            for(n = 0; n < 2; n = n + 1) begin: half
                SRAM_512X45 u_sram (
                    .clk(clk),
                    .enable((h_read | h_write) & (h_addr[9] == b)),
                    .write(h_write),
                    .addr(h_addr[8:0]),
                    .wdata({9'd0, wait_h[36*n +: 36]}),
                    .rdata(h_rdata[b][45*n +: 45])
                );
            end
        end
    endgenerate

    //=============================================================
    //                         QRD Control
    //=============================================================
    // QRD takes a matrix every 16 of its cycles, 8 cycles of clk. The columns are read in the first 4.
    assign read_start = (read_cnt == 3'd0) & ~wait_valid & (read_k < complete_num);
    assign h_read = read_start | ((read_cnt != 3'd0) & ~read_cnt[2]);

    always @(posedge clk or negedge sync_rst_n) begin
        if(!sync_rst_n) begin
            read_cnt <= 3'd0;
            read_k <= 8'd0;
            complete_num <= 8'd0;
        end
        else begin
            if(read_start || read_cnt != 3'd0) read_cnt <= read_cnt + 3'd1;
            if(read_cnt == 3'd3) read_k <= (read_k == LAST_K)? 8'd0 : read_k + 8'd1;

            if(h_write && wait_tx == 2'd3) complete_num <= wait_k + 8'd1;
            else if(read_cnt == 3'd3 && read_k == LAST_K) complete_num <= 8'd0;
        end
    end

    always @(posedge clk or negedge sync_rst_n) begin
        if(!sync_rst_n) begin
            h_valid <= 1'b0;
            h_bank <= 1'b0;
            h_k <= 8'd0;
            clk_toggle <= 1'b0;
        end
        else begin
            h_valid <= h_read;
            h_bank <= h_addr[9];
            h_k <= read_k;
            clk_toggle <= ~clk_toggle;
        end
    end

    // QRD wants in_valid for one of its cycles. In the second one the data has had the whole cycle of clk to arrive.
    always @(posedge clk_2x or negedge sync_rst_n) begin
        if(!sync_rst_n) clk_toggle_2x <= 1'b0;
        else clk_toggle_2x <= clk_toggle;
    end

    assign second_half = (clk_toggle == clk_toggle_2x);

    QRD u_qrd (
        .clk(clk_2x),
        .rst_n(sync_rst_n),
        .in_valid(h_valid & second_half),
        .in_k(h_k),
        .in_h_re((h_bank)? h_rdata[1][35:0] : h_rdata[0][35:0]),
        .in_h_im((h_bank)? h_rdata[1][80:45] : h_rdata[0][80:45]),
        .out_valid(qrd_valid),
        .out_k(qrd_k),
        .out_col(qrd_col),
        .out_re(qrd_re),
        .out_im(qrd_im)
    );

    //=============================================================
    //                        Hold Register
    //=============================================================
    // A column stays for two cycles of clk_2x, so clk sees each of them exactly once
    assign hold_valid = (hold_cnt != 2'd0);

    always @(posedge clk_2x or negedge sync_rst_n) begin
        if(!sync_rst_n) hold_cnt <= 2'd0;
        else hold_cnt <= {hold_cnt[0], qrd_valid};
    end

    always @(posedge clk_2x) begin
        if(qrd_valid) begin
            hold_k <= qrd_k;
            hold_col <= qrd_col;
            hold_re <= qrd_re;
            hold_im <= qrd_im;
        end
    end

    //=============================================================
    //                     Four Words of Q^H and R
    //=============================================================
    // Q^H is written column by column. The columns of R have 9, 27, 45 and 63 bits, so they are packed into four words of
    // 36 bits, and word n is written together with column n + 1:
    //     word 0 = {r11, r01, r00}, word 1 = {r12, r02}, word 2 = {r13, r03}, word 3 = {r33, r23, r22}
    assign q_write = hold_valid & hold_col[2];
    assign r_write = hold_valid & (hold_col != 3'd0) & (hold_col <= 3'd4);
    assign r_word = hold_col - 3'd1;

    always @(*) begin
        case(hold_col)
            3'd1: r_wdata = {hold_re[17:9], hold_im[8:0], hold_re[8:0], r_left[8:0]};
            3'd4: r_wdata = r_left;
            default: r_wdata = {hold_im[17:9], hold_re[17:9], hold_im[8:0], hold_re[8:0]};
        endcase
    end

    always @(posedge clk) begin
        if(hold_valid && hold_col == 3'd0) r_left[8:0] <= hold_re[8:0];
        else if(hold_valid && hold_col == 3'd2) r_left[8:0] <= hold_re[26:18];
        if(hold_valid && hold_col == 3'd3) r_left[35:9] <= {hold_re[35:27], hold_im[26:18], hold_re[26:18]};
    end

    //=============================================================
    //                           Two Lanes
    //=============================================================
    generate
        for(n = 0; n < 2; n = n + 1) begin: lane
            RX_LANE u_lane (
                .clk(clk),
                .clk_4x(clk_4x),
                .rst_n(sync_rst_n),
                .clk_toggle(clk_toggle),
                .y_write(in_data & (in_k[0] == n)),
                .y_wdata({in_y_im, in_y_re}),
                .q_write(q_write & (hold_k[0] == n)),
                .q_waddr({hold_k[7:1], hold_col[1:0]}),
                .q_wdata({hold_im, hold_re}),
                .r_write(r_write & (hold_k[0] == n)),
                .r_waddr({hold_k[7:1], r_word[1:0]}),
                .r_wdata(r_wdata),
                .in_margin(margin),
                .in_inv_n0(inv_n0),
                .out_valid(out_valid[n]),
                .out_cw(out_cw[2*n +: 2]),
                .out_bits(out_bits[27*n +: 27]),
                .out_ok(out_ok[n])
            );
        end
    endgenerate

endmodule

// One lane, from y to the information bits. The subcarriers of a symbol are 0 to 121 here.
module RX_LANE (
    input clk,
    input clk_4x,
    input rst_n,
    input clk_toggle, // changes in every cycle of clk
    input y_write, // can not wait
    input [71:0] y_wdata, // {im, re}
    input q_write, // can not wait
    input [8:0] q_waddr, // {k, column}
    input [71:0] q_wdata,
    input r_write, // can not wait
    input [8:0] r_waddr, // {k, word}
    input [35:0] r_wdata,
    input [6:0] in_margin,
    input [4:0] in_inv_n0,

    output out_valid,
    output [1:0] out_cw,
    output [26:0] out_bits,
    output out_ok
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam [6:0] LAST_K = 7'd121;

    genvar h;

    // y memory
    reg [3:0] y_write_ptr, y_read_ptr;
    reg [4:0] y_stored;
    wire [95:0] y_rdata;

    // QHY control
    reg [5:0] waiting; // vectors between the y memory and MIMO_DET, up to 32 because each has a place in the FIFO
    reg [6:0] read_k;
    reg [1:0] read_col;
    wire read_en, read_start;
    reg load_valid; // one cycle after the read
    reg [1:0] load_col;
    reg [6:0] load_k;
    wire [89:0] q_rdata;

    // QHY
    reg column_valid;
    reg [1:0] column_col;
    reg [6:0] column_k;
    reg [71:0] column_qh, column_y;
    reg clk_toggle_4x;
    wire first_quarter; // of a cycle of clk
    wire qhy_valid;
    wire [6:0] qhy_k;
    wire [39:0] qhy_y_re, qhy_y_im;

    // FIFO
    reg [86:0] fifo [0:31];
    reg [5:0] fifo_write_ptr, fifo_read_ptr;
    wire [86:0] fifo_rdata;

    // R control
    reg [6:0] r_k;
    reg [1:0] r_word;
    reg r_busy; // from the start of a read until MIMO_DET has taken R
    wire r_read, r_start;
    reg r_load_valid, r_load_end;
    wire [44:0] r_rdata;
    reg [143:0] r_data; // word n at [36*n +: 36]
    reg r_toggle; // changes when r_data is complete

    // MIMO_DET
    wire det_in_valid, det_in_ready, det_pop;
    reg pop_toggle; // changes when MIMO_DET takes a vector
    reg pop_seen;
    wire popped;
    wire det_valid;
    wire [6:0] det_k;
    wire [15:0] det_x;
    wire [6:0] det_ped;
    wire [111:0] det_other;

    // LLR, DEINTER and LDPC_DEC
    wire llr_valid;
    wire [6:0] llr_k;
    wire [79:0] llr_data;
    wire deinter_valid, ldpc_ready;
    wire [1:0] deinter_cw;
    wire [134:0] deinter_llr;

    //=============================================================
    //                          y Memory
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            y_write_ptr <= 4'd0;
            y_read_ptr <= 4'd0;
            y_stored <= 5'd0;
        end
        else begin
            // A write and a read never happen in the same cycle
            if(y_write) begin
                y_write_ptr <= y_write_ptr + 4'd1;
                y_stored <= y_stored + 5'd1;
            end
            else if(read_start) begin
                y_read_ptr <= y_read_ptr + 4'd1;
                y_stored <= y_stored - 5'd1;
            end
        end
    end

    SRAM_16X96 u_y_sram (
        .clk(clk),
        .enable(y_write | read_start),
        .write(y_write),
        .addr((y_write)? y_write_ptr : y_read_ptr),
        .wdata({24'd0, y_wdata}),
        .rdata(y_rdata)
    );

    //=============================================================
    //                         QHY Control
    //=============================================================
    // Q^H of a frame is always complete before its data arrives (SPEC 4.2), so only y has to be there
    assign read_start = (read_col == 2'd0) & (y_stored != 5'd0) & ~waiting[5] & ~y_write & ~q_write;
    assign read_en = read_start | ((read_col != 2'd0) & ~q_write);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            waiting <= 6'd0;
            read_k <= 7'd0;
            read_col <= 2'd0;
        end
        else begin
            waiting <= waiting + {5'd0, read_start} - {5'd0, popped};
            if(read_en) read_col <= read_col + 2'd1;
            if(read_en && read_col == 2'd3) read_k <= (read_k == LAST_K)? 7'd0 : read_k + 7'd1;
        end
    end

    generate
        for(h = 0; h < 2; h = h + 1) begin: q_memory
            SRAM_512X45 u_sram (
                .clk(clk),
                .enable(q_write | read_en),
                .write(q_write),
                .addr((q_write)? q_waddr : {read_k, read_col}),
                .wdata({9'd0, q_wdata[36*h +: 36]}),
                .rdata(q_rdata[45*h +: 45])
            );
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            load_valid <= 1'b0;
            column_valid <= 1'b0;
        end
        else begin
            load_valid <= read_en;
            column_valid <= load_valid;
        end
    end

    always @(posedge clk) begin
        if(read_en) begin
            load_col <= read_col;
            load_k <= read_k;
        end
        if(load_valid) begin
            column_col <= load_col;
            column_k <= load_k;
            column_qh <= {q_rdata[80:45], q_rdata[35:0]};
        end
        // The memory shows y only in the cycle of column 0
        if(load_valid && load_col == 2'd0) column_y <= y_rdata[71:0];
    end

    //=============================================================
    //                             QHY
    //=============================================================
    // QHY wants in_valid for one of its cycles
    always @(posedge clk_4x or negedge rst_n) begin
        if(!rst_n) clk_toggle_4x <= 1'b0;
        else clk_toggle_4x <= clk_toggle;
    end

    assign first_quarter = clk_toggle ^ clk_toggle_4x;

    QHY u_qhy (
        .clk(clk_4x),
        .rst_n(rst_n),
        .in_valid(column_valid & first_quarter),
        .in_col(column_col),
        .in_k(column_k),
        .in_qh_re(column_qh[35:0]),
        .in_qh_im(column_qh[71:36]),
        .in_y_re(column_y[35:0]),
        .in_y_im(column_y[71:36]),
        .out_valid(qhy_valid),
        .out_k(qhy_k),
        .out_y_re(qhy_y_re),
        .out_y_im(qhy_y_im)
    );

    //=============================================================
    //                             FIFO
    //=============================================================
    assign fifo_rdata = fifo[fifo_read_ptr[4:0]];

    always @(posedge clk_4x or negedge rst_n) begin
        if(!rst_n) begin
            fifo_write_ptr <= 6'd0;
            fifo_read_ptr <= 6'd0;
        end
        else begin
            if(qhy_valid) fifo_write_ptr <= fifo_write_ptr + 6'd1;
            if(det_pop) fifo_read_ptr <= fifo_read_ptr + 6'd1;
        end
    end

    always @(posedge clk_4x) begin
        if(qhy_valid) fifo[fifo_write_ptr[4:0]] <= {qhy_k, qhy_y_im, qhy_y_re};
    end

    //=============================================================
    //                          R Control
    //=============================================================
    // R of the next vector is read as soon as MIMO_DET has taken the last one. R was written before Q^H.
    assign r_start = (r_word == 2'd0) & (waiting != 6'd0) & ~r_busy & ~r_write;
    assign r_read = r_start | ((r_word != 2'd0) & ~r_write);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            r_k <= 7'd0;
            r_word <= 2'd0;
            r_busy <= 1'b0;
        end
        else begin
            if(r_read) r_word <= r_word + 2'd1;
            if(r_read && r_word == 2'd3) r_k <= (r_k == LAST_K)? 7'd0 : r_k + 7'd1;

            if(r_start) r_busy <= 1'b1;
            else if(popped) r_busy <= 1'b0;
        end
    end

    SRAM_512X45 u_r_sram (
        .clk(clk),
        .enable(r_write | r_read),
        .write(r_write),
        .addr((r_write)? r_waddr : {r_k, r_word}),
        .wdata({9'd0, r_wdata}),
        .rdata(r_rdata)
    );

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            r_load_valid <= 1'b0;
            r_load_end <= 1'b0;
            r_toggle <= 1'b0;
        end
        else begin
            r_load_valid <= r_read;
            r_load_end <= r_read & (r_word == 2'd3);
            r_toggle <= r_toggle ^ r_load_end;
        end
    end

    always @(posedge clk) begin
        if(r_load_valid) r_data <= {r_rdata[35:0], r_data[143:36]};
    end

    //=============================================================
    //                          MIMO_DET
    //=============================================================
    // The two toggles differ while R is there and not yet taken
    assign det_in_valid = (r_toggle ^ pop_toggle) & (fifo_write_ptr != fifo_read_ptr);
    assign det_pop = det_in_valid & det_in_ready;
    assign popped = pop_toggle ^ pop_seen;

    always @(posedge clk_4x or negedge rst_n) begin
        if(!rst_n) pop_toggle <= 1'b0;
        else pop_toggle <= pop_toggle ^ det_pop;
    end

    // There are at least 24 cycles of clk_4x between two vectors, so clk sees every change
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) pop_seen <= 1'b0;
        else pop_seen <= pop_toggle;
    end

    MIMO_DET u_mimo_det (
        .clk(clk_4x),
        .rst_n(rst_n),
        .in_valid(det_in_valid),
        .in_k(fifo_rdata[86:80]),
        .in_y_re(fifo_rdata[39:0]),
        .in_y_im(fifo_rdata[79:40]),
        .in_r_diag({r_data[143:135], r_data[116:108], r_data[35:27], r_data[8:0]}),
        .in_r_re({r_data[125:117], r_data[98:90], r_data[62:54], r_data[80:72], r_data[44:36], r_data[17:9]}),
        .in_r_im({r_data[134:126], r_data[107:99], r_data[71:63], r_data[89:81], r_data[53:45], r_data[26:18]}),
        .in_margin(in_margin),
        .in_ready(det_in_ready),
        .out_valid(det_valid),
        .out_k(det_k),
        .out_x(det_x),
        .out_ped(det_ped),
        .out_other(det_other)
    );

    //=============================================================
    //                  LLR, DEINTER and LDPC_DEC
    //=============================================================
    LLR u_llr (
        .clk(clk_4x),
        .rst_n(rst_n),
        .in_valid(det_valid),
        .in_k(det_k),
        .in_x(det_x),
        .in_ped(det_ped),
        .in_other(det_other),
        .in_inv_n0(in_inv_n0),
        .out_valid(llr_valid),
        .out_k(llr_k),
        .out_llr(llr_data)
    );

    DEINTER u_deinter (
        .clk_fast(clk_4x),
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(llr_valid),
        .in_k(llr_k),
        .in_llr(llr_data),
        .out_ready(ldpc_ready),
        .out_valid(deinter_valid),
        .out_cw(deinter_cw),
        .out_llr(deinter_llr)
    );

    LDPC_DEC u_ldpc_dec (
        .clk(clk_4x),
        .clk_slow(clk),
        .rst_n(rst_n),
        .in_valid(deinter_valid),
        .in_cw(deinter_cw),
        .in_llr(deinter_llr),
        .in_ready(ldpc_ready),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_bits(out_bits),
        .out_ok(out_ok)
    );

endmodule
