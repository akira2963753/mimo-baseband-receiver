/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    LDPC_DEC.v
* Project:      MIMO Baseband Receiver
* Module:       LDPC_DEC
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

// Layered normalized min-sum decoder for the LDPC code of IEEE 802.11n with 648 bits and rate 1/2.
//
// A codeword is 24 columns of 27 bits, and a layer is 27 checks that use one bit of each of its 7 or 8 columns. One column is
// read per cycle, and 27 lanes work on the 27 checks at the same time. The seven pipeline stages are select, rotate, subtract,
// min search, x 0.875, add and limit. The next layer starts before the layer before is written back. The order of the columns
// in the tables at the end of this file makes sure that no sum is read too early (01_sw/gen/ldpc_schedule.py).
module LDPC_DEC (
    input clk, // 1.6 GHz
    input clk_slow, // 400 MHz, for in_*
    input rst_n,
    input in_valid,
    input [1:0] in_cw,
    input [134:0] in_llr, // S3.1, LLR j in [5*j +: 5]

    output in_ready,
    output reg out_valid, // 12 cycles without a gap, nothing can stop them
    output reg [1:0] out_cw,
    output reg [26:0] out_bits, // bit j of the column in [j]
    output reg out_ok // all checks of this codeword hold
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam [3:0] MAX_ITERATION = 4'd12;
    localparam [7:0] LAST_STEP = 8'd130; // an iteration is 131 cycles
    localparam [4:0] LAST_COLUMN = 5'd23;
    localparam [4:0] LAST_INFO_COLUMN = 5'd11;
    localparam [4:0] NONE = 5'd31; // no block at this place of the base matrix

    genvar c, j, n, r;

    // FIFO
    wire fifo_empty;
    wire [1:0] fifo_cw;
    wire [134:0] fifo_llr;
    wire [215:0] fifo_sums;

    // Controller
    reg decoding; // 0: load a codeword
    reg [4:0] load_column;
    reg [1:0] decode_cw;
    wire load_en, load_end;
    wire step_en;
    reg [7:0] step; // address of the tables, one cycle ahead of the select stage
    reg [3:0] iteration; // complete iterations
    reg [2:0] check_valid;
    wire finish;

    // Sums, S6.1. Row r of a column holds bit (r + shift) mod 27, with the shift of the last layer that used the column.
    reg [215:0] sums [0:23];
    wire sum_write;
    wire [4:0] sum_column;
    wire [215:0] sum_data;
    wire [647:0] sum_signs;

    // Stage 1: select
    wire [22:0] read_entry;
    reg select_valid, select_last;
    reg [2:0] select_position, select_slot;
    reg [4:0] select_column, select_shift, select_first_shift;

    // Stage 2: rotate, and the old messages
    reg rotate_valid, rotate_last, rotate_first_iteration;
    reg [2:0] rotate_position, rotate_slot;
    reg [4:0] rotate_shift;
    reg [215:0] rotate_sums;
    wire [431:0] rotate_double;

    // Stage 3: subtract, stage 4: min search, stage 5: x 0.875
    reg subtract_valid, subtract_last;
    reg [2:0] subtract_position, subtract_slot;
    reg [215:0] subtract_sums;
    reg search_valid, search_last;
    reg [2:0] search_position;
    reg scale_valid;

    // Stage 6: add, stage 7: limit
    wire [16:0] add_entry;
    reg add_valid, add_first;
    reg [3:0] add_layer;
    reg [2:0] add_position, add_slot;
    reg [4:0] add_column;
    reg limit_valid;
    reg [4:0] limit_column;
    wire [215:0] limit_sums;

    // Message memory, one word per layer
    wire [4:0] fetch_entry;
    reg fetch_valid, fetch_done;
    reg [3:0] fetch_layer;
    wire message_write;
    wire [566:0] new_messages;
    wire [575:0] message_rdata;
    reg [566:0] old_messages;

    // Parity check
    reg [323:0] odd;
    reg [11:0] layer_odd;
    reg check_failed;

    // Output
    reg send_valid, send_ok;
    reg [1:0] send_cw;
    reg [4:0] send_column;
    wire [26:0] info_bits [0:11];

    // Shifts of the base matrix. Bit (r + shift) mod 27 of the column belongs to check r of the layer.
    function [4:0] base_shift;
        input integer layer;
        input integer column;
        reg [119:0] row;
        begin
            case(layer)
                0: row = {5'd0, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd0, 5'd31, 5'd31, 5'd0, 5'd1, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                1: row = {5'd22, 5'd0, 5'd31, 5'd31, 5'd17, 5'd31, 5'd0, 5'd0, 5'd12, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                2: row = {5'd6, 5'd31, 5'd0, 5'd31, 5'd10, 5'd31, 5'd31, 5'd31, 5'd24, 5'd31, 5'd0, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                3: row = {5'd2, 5'd31, 5'd31, 5'd0, 5'd20, 5'd31, 5'd31, 5'd31, 5'd25, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                4: row = {5'd23, 5'd31, 5'd31, 5'd31, 5'd3, 5'd31, 5'd31, 5'd31, 5'd0, 5'd31, 5'd9, 5'd11, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                5: row = {5'd24, 5'd31, 5'd23, 5'd1, 5'd17, 5'd31, 5'd3, 5'd31, 5'd10, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31};
                6: row = {5'd25, 5'd31, 5'd31, 5'd31, 5'd8, 5'd31, 5'd31, 5'd31, 5'd7, 5'd18, 5'd31, 5'd31, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31, 5'd31};
                7: row = {5'd13, 5'd24, 5'd31, 5'd31, 5'd0, 5'd31, 5'd8, 5'd31, 5'd6, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31, 5'd31};
                8: row = {5'd7, 5'd20, 5'd31, 5'd16, 5'd22, 5'd10, 5'd31, 5'd31, 5'd23, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31, 5'd31};
                9: row = {5'd11, 5'd31, 5'd31, 5'd31, 5'd19, 5'd31, 5'd31, 5'd31, 5'd13, 5'd31, 5'd3, 5'd17, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0, 5'd31};
                10: row = {5'd25, 5'd31, 5'd8, 5'd31, 5'd23, 5'd18, 5'd31, 5'd14, 5'd9, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0, 5'd0};
                11: row = {5'd3, 5'd31, 5'd31, 5'd31, 5'd16, 5'd31, 5'd31, 5'd2, 5'd25, 5'd5, 5'd31, 5'd31, 5'd1, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd31, 5'd0};
                default: row = {24{5'd31}};
            endcase
            base_shift = row[5*(23 - column) +: 5];
        end
    endfunction

    // Shift of the last layer that uses the column, which is how the column is stored after an iteration
    function [4:0] stored_shift;
        input integer column;
        integer layer;
        begin
            stored_shift = 5'd0;
            for(layer = 0; layer < 12; layer = layer + 1) begin
                if(base_shift(layer, column) != 5'd31) stored_shift = base_shift(layer, column);
            end
        end
    endfunction

    //=============================================================
    //                    FIFO: 400 MHz to 1.6 GHz
    //=============================================================
    LDPC_FIFO u_fifo (
        .clk_write(clk_slow),
        .clk_read(clk),
        .rst_n(rst_n),
        .write_en(in_valid),
        .write_data({in_cw, in_llr}),
        .read_en(load_en),
        .ready(in_ready),
        .empty(fifo_empty),
        .read_data({fifo_cw, fifo_llr})
    );

    generate
        for(j = 0; j < 27; j = j + 1) begin: extend
            assign fifo_sums[8*j +: 8] = {{3{fifo_llr[5*j+4]}}, fifo_llr[5*j +: 5]};
        end
    endgenerate

    //=============================================================
    //                          Controller
    //=============================================================
    // The next iteration starts before the check of the last one is ready. It is dropped if the checks hold: its first new
    // sum is written long after that, and the messages are only used by this codeword.
    assign load_en = ~decoding & ~fifo_empty;
    assign load_end = load_en & (load_column == LAST_COLUMN);
    assign step_en = decoding | load_end;
    assign finish = check_valid[2] & (~check_failed | (iteration == MAX_ITERATION));

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            decoding <= 1'b0;
            load_column <= 5'd0;
            decode_cw <= 2'd0;
            step <= 8'd0;
            iteration <= 4'd0;
            check_valid <= 3'd0;
        end
        else begin
            if(load_end) decoding <= 1'b1;
            else if(finish) decoding <= 1'b0;

            if(load_en) load_column <= (load_end)? 5'd0 : load_column + 5'd1;
            if(load_en) decode_cw <= fifo_cw;

            if(finish || !step_en || step == LAST_STEP) step <= 8'd0;
            else step <= step + 8'd1;

            if(!decoding) iteration <= 4'd0;
            else if(step == 8'd0) iteration <= iteration + 4'd1;

            // The last sum of an iteration is ready in the cycle with step 1
            check_valid <= {check_valid[1:0], decoding & (step == 8'd1) & (iteration != 4'd0)};
        end
    end

    //=============================================================
    //                             Sums
    //=============================================================
    assign sum_write = load_en | limit_valid;
    assign sum_column = (limit_valid)? limit_column : load_column;
    assign sum_data = (limit_valid)? limit_sums : fifo_sums;

    always @(posedge clk) begin
        if(sum_write) sums[sum_column] <= sum_data;
    end

    generate
        for(c = 0; c < 24; c = c + 1) begin: column
            for(r = 0; r < 27; r = r + 1) begin: row
                assign sum_signs[27*c + r] = sums[c][8*r + 7];
            end
        end
    endgenerate

    //=============================================================
    //                       Stage 1: Select
    //=============================================================
    LDPC_READ_TABLE u_read_table (
        .step(step),
        .entry(read_entry)
    );

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            {select_valid, select_last, select_position, select_column, select_slot} <= 13'd0;
            {select_shift, select_first_shift} <= 10'd0;
        end
        else begin
            select_valid <= step_en & read_entry[22];
            {select_last, select_position, select_column, select_slot} <= read_entry[21:10];
            {select_shift, select_first_shift} <= read_entry[9:0];
        end
    end

    //=============================================================
    //              Stage 2: Rotate, and the Old Message
    //=============================================================
    // Registers without reset only hold data, their valid bits have one
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            {rotate_valid, rotate_last, rotate_first_iteration} <= 3'd0;
            {rotate_position, rotate_slot} <= 6'd0;
            rotate_shift <= 5'd0;
        end
        else begin
            rotate_valid <= select_valid;
            rotate_last <= select_last;
            rotate_first_iteration <= (iteration == 4'd0);
            rotate_position <= select_position;
            rotate_slot <= select_slot;
            rotate_shift <= (iteration == 4'd0)? select_first_shift : select_shift;
        end
    end

    always @(posedge clk) begin
        rotate_sums <= sums[select_column];
    end

    assign rotate_double = {rotate_sums, rotate_sums};

    always @(posedge clk) begin
        subtract_sums <= rotate_double[{rotate_shift, 3'b000} +: 216];
    end

    //=============================================================
    //            Stages 3 to 7: One Lane for Every Check
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            {subtract_valid, subtract_last, subtract_position, subtract_slot} <= 8'd0;
            {search_valid, search_last, search_position} <= 5'd0;
            scale_valid <= 1'b0;
        end
        else begin
            {subtract_valid, subtract_last, subtract_position, subtract_slot} <= {rotate_valid, rotate_last, rotate_position, rotate_slot};
            {search_valid, search_last, search_position} <= {subtract_valid, subtract_last, subtract_position};
            scale_valid <= search_valid & search_last;
        end
    end

    LDPC_ADD_TABLE u_add_table (
        .step(step),
        .entry(add_entry)
    );

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            {add_valid, add_first, add_layer, add_position, add_column, add_slot} <= 17'd0;
            limit_valid <= 1'b0;
            limit_column <= 5'd0;
        end
        else begin
            add_valid <= decoding & ~finish & add_entry[16];
            {add_first, add_layer, add_position, add_column, add_slot} <= add_entry[15:0];
            limit_valid <= add_valid;
            limit_column <= add_column;
        end
    end

    generate
        for(r = 0; r < 27; r = r + 1) begin: lane
            LDPC_LANE u_lane (
                .clk(clk),
                .old_message(old_messages[21*r +: 21]),
                .old_position(rotate_position),
                .old_zero(rotate_first_iteration),
                .in_sum(subtract_sums[8*r +: 8]),
                .in_valid(subtract_valid),
                .in_slot(subtract_slot),
                .search_valid(search_valid),
                .search_position(search_position),
                .scale_valid(scale_valid),
                .add_position(add_position),
                .add_slot(add_slot),
                .new_message(new_messages[21*r +: 21]),
                .out_sum(limit_sums[8*r +: 8])
            );
        end
    endgenerate

    //=============================================================
    //                        Message Memory
    //=============================================================
    // One read and one write per layer, never in the same cycle. In the first iteration the lanes take 0 instead.
    LDPC_FETCH_TABLE u_fetch_table (
        .step(step),
        .entry(fetch_entry)
    );

    assign message_write = add_valid & add_first;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            fetch_valid <= 1'b0;
            fetch_layer <= 4'd0;
            fetch_done <= 1'b0;
        end
        else begin
            fetch_valid <= decoding & ~finish & fetch_entry[4];
            fetch_layer <= fetch_entry[3:0];
            fetch_done <= fetch_valid;
        end
    end

    generate
        for(n = 0; n < 6; n = n + 1) begin: message_memory
            wire [95:0] wdata;

            if(n < 5) assign wdata = new_messages[96*n +: 96];
            else assign wdata = {9'd0, new_messages[566:480]};

            SRAM_16X96 u_sram (
                .clk(clk),
                .enable(message_write | fetch_valid),
                .write(message_write),
                .addr((message_write)? add_layer : fetch_layer),
                .wdata(wdata),
                .rdata(message_rdata[96*n +: 96])
            );
        end
    endgenerate

    always @(posedge clk) begin
        if(fetch_done) old_messages <= message_rdata[566:0];
    end

    //=============================================================
    //                    Parity Check: 3 Cycles
    //=============================================================
    // After an iteration every column is stored in the same way, so the checks are only wires and XOR gates
    generate
        for(n = 0; n < 12; n = n + 1) begin: check_layer
            for(r = 0; r < 27; r = r + 1) begin: check
                wire [23:0] used;

                for(c = 0; c < 24; c = c + 1) begin: bits
                    if(base_shift(n, c) == NONE) assign used[c] = 1'b0;
                    else assign used[c] = sum_signs[27*c + (r + base_shift(n, c) + 27 - stored_shift(c)) % 27];
                end

                always @(posedge clk) begin
                    odd[27*n + r] <= ^used;
                end
            end

            always @(posedge clk) begin
                layer_odd[n] <= |odd[27*n +: 27];
            end
        end
    endgenerate

    always @(posedge clk) begin
        check_failed <= |layer_odd;
    end

    //=============================================================
    //                            Output
    //=============================================================
    // The next codeword is loaded at the same time, but it never overwrites a column before it is sent
    generate
        for(c = 0; c < 12; c = c + 1) begin: info_column
            for(j = 0; j < 27; j = j + 1) begin: info_bit
                assign info_bits[c][j] = sum_signs[27*c + (j + 27 - stored_shift(c)) % 27];
            end
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            send_valid <= 1'b0;
            send_ok <= 1'b0;
            send_cw <= 2'd0;
            send_column <= 5'd0;
        end
        else if(finish) begin
            send_valid <= 1'b1;
            send_ok <= ~check_failed;
            send_cw <= decode_cw;
            send_column <= 5'd0;
        end
        else if(send_valid) begin
            send_valid <= (send_column != LAST_INFO_COLUMN);
            send_column <= send_column + 5'd1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            out_valid <= 1'b0;
            out_cw <= 2'd0;
            out_bits <= 27'd0;
            out_ok <= 1'b0;
        end
        else begin
            out_valid <= send_valid;
            out_cw <= (send_valid)? send_cw : 2'd0;
            out_bits <= (send_valid)? info_bits[send_column[3:0]] : 27'd0;
            out_ok <= send_valid & send_ok;
        end
    end

endmodule

// One check of the current layer. A message set is {signs, index, second, smallest}: the message for the column at position
// index is the second smallest value, all others get the smallest one.
module LDPC_LANE (
    input clk,
    input [20:0] old_message,
    input [2:0] old_position, // one cycle before in_sum
    input old_zero,
    input [7:0] in_sum, // S6.1, one column per cycle
    input in_valid,
    input [2:0] in_slot,
    input search_valid,
    input [2:0] search_position,
    input scale_valid,
    input [2:0] add_position,
    input [2:0] add_slot,

    output [20:0] new_message,
    output [7:0] out_sum // S6.1, one cycle after add_position
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // Old message
    wire [4:0] old_size;
    reg [5:0] old_value;

    // Subtract
    wire [8:0] difference;
    reg [7:0] value;
    reg [7:0] buffer [0:7]; // the columns that wait for the new message

    // Min search
    wire [7:0] value_abs;
    wire [4:0] size; // limited to 15.5
    reg [4:0] smallest, second;
    reg [2:0] index;
    reg [7:0] signs;

    // x 0.875
    wire [7:0] smallest_x7, second_x7;
    reg [4:0] new_smallest, new_second;
    reg [2:0] new_index;
    reg [7:0] new_signs;

    // Add
    wire [4:0] new_size;
    wire [5:0] new_value;
    reg [8:0] total;

    // Limits a sum to +-63.5
    function [7:0] limit;
        input [8:0] number;
        begin
            if(!number[8] && number[7]) limit = 8'h7F;
            else if(number[8] && number[7:0] <= 8'h80) limit = 8'h81;
            else limit = number[7:0];
        end
    endfunction

    //=============================================================
    //              Subtract the Old Message (Stage 3)
    //=============================================================
    assign old_size = (old_message[12:10] == old_position)? old_message[9:5] : old_message[4:0];

    always @(posedge clk) begin
        if(old_zero) old_value <= 6'd0;
        else if(old_message[13 + old_position]) old_value <= 6'd0 - {1'b0, old_size};
        else old_value <= {1'b0, old_size};
    end

    assign difference = {in_sum[7], in_sum} - {{3{old_value[5]}}, old_value};

    always @(posedge clk) begin
        value <= limit(difference);
        if(in_valid) buffer[in_slot] <= limit(difference);
    end

    //=============================================================
    //                     Min Search (Stage 4)
    //=============================================================
    assign value_abs = (value[7])? 8'd0 - value : value;
    assign size = (|value_abs[7:5])? 5'd31 : value_abs[4:0];

    always @(posedge clk) begin
        if(search_valid && search_position == 3'd0) begin
            smallest <= size;
            second <= 5'd31;
            index <= 3'd0;
            signs <= {7'd0, value[7]};
        end
        else if(search_valid) begin
            signs[search_position] <= value[7];
            if(size < smallest) begin
                smallest <= size;
                second <= smallest;
                index <= search_position;
            end
            else if(size < second) second <= size;
        end
    end

    //=============================================================
    //                      x 0.875 (Stage 5)
    //=============================================================
    // 8 times minus 1 time, without the lowest 3 bits. Not rounded: a small message would not get smaller.
    assign smallest_x7 = {smallest, 3'b000} - {3'd0, smallest};
    assign second_x7 = {second, 3'b000} - {3'd0, second};

    always @(posedge clk) begin
        if(scale_valid) begin
            new_smallest <= smallest_x7[7:3];
            new_second <= second_x7[7:3];
            new_index <= index;
            new_signs <= signs ^ {8{^signs}}; // the product of the signs of the other columns
        end
    end

    assign new_message = {new_signs, new_index, new_second, new_smallest};

    //=============================================================
    //                 Add and Limit (Stages 6 and 7)
    //=============================================================
    assign new_size = (new_index == add_position)? new_second : new_smallest;
    assign new_value = (new_signs[add_position])? 6'd0 - {1'b0, new_size} : {1'b0, new_size};

    always @(posedge clk) begin
        total <= {buffer[add_slot][7], buffer[add_slot]} + {{3{new_value[5]}}, new_value};
    end

    assign out_sum = limit(total);

endmodule

// 8 words, from clk_write to clk_read
module LDPC_FIFO (
    input clk_write,
    input clk_read,
    input rst_n,
    input write_en,
    input [136:0] write_data,
    input read_en,

    output ready, // of clk_write, a word is written if write_en and ready are high
    output empty, // of clk_read
    output [136:0] read_data
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // Only one bit of a Gray code changes at a time, so the other clock never sees a wrong pointer
    reg [136:0] mem [0:7];
    reg [3:0] write_ptr, read_ptr;
    wire [3:0] next_write_ptr, next_read_ptr;
    reg [3:0] write_gray, read_gray;
    reg [3:0] write_sync [0:1]; // write_gray seen by clk_read
    reg [3:0] read_sync [0:1]; // read_gray seen by clk_write

    //=============================================================
    //                          Write Clock
    //=============================================================
    // Full: the pointers differ by 8, which inverts the two highest bits of the Gray code
    assign ready = (write_gray != {~read_sync[1][3:2], read_sync[1][1:0]});
    assign next_write_ptr = write_ptr + 4'd1;

    always @(posedge clk_write or negedge rst_n) begin
        if(!rst_n) begin
            write_ptr <= 4'd0;
            write_gray <= 4'd0;
            read_sync[0] <= 4'd0;
            read_sync[1] <= 4'd0;
        end
        else begin
            read_sync[0] <= read_gray;
            read_sync[1] <= read_sync[0];
            if(write_en && ready) begin
                write_ptr <= next_write_ptr;
                write_gray <= next_write_ptr ^ {1'b0, next_write_ptr[3:1]};
            end
        end
    end

    always @(posedge clk_write) begin
        if(write_en && ready) mem[write_ptr[2:0]] <= write_data;
    end

    //=============================================================
    //                          Read Clock
    //=============================================================
    assign empty = (write_sync[1] == read_gray);
    assign next_read_ptr = read_ptr + 4'd1;
    assign read_data = mem[read_ptr[2:0]];

    always @(posedge clk_read or negedge rst_n) begin
        if(!rst_n) begin
            read_ptr <= 4'd0;
            read_gray <= 4'd0;
            write_sync[0] <= 4'd0;
            write_sync[1] <= 4'd0;
        end
        else begin
            write_sync[0] <= write_gray;
            write_sync[1] <= write_sync[0];
            if(read_en) begin
                read_ptr <= next_read_ptr;
                read_gray <= next_read_ptr ^ {1'b0, next_read_ptr[3:1]};
            end
        end
    end

endmodule

// The three tables are printed by 01_sw/gen/ldpc_schedule.py.
// Which column is read in every cycle: {valid, last of the layer, position, column, buffer slot, shift, shift in iteration 1}
module LDPC_READ_TABLE (
    input [7:0] step,

    output reg [22:0] entry
);

    always @(*) begin
        case(step)
            8'd0: entry = {1'b1, 1'b0, 3'd0, 5'd5, 3'd0, 5'd9, 5'd0}; // layer 0
            8'd1: entry = {1'b1, 1'b0, 3'd1, 5'd11, 3'd1, 5'd10, 5'd0};
            8'd2: entry = {1'b1, 1'b0, 3'd2, 5'd13, 3'd2, 5'd0, 5'd0};
            8'd3: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd3, 5'd24, 5'd0};
            8'd4: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd4, 5'd11, 5'd0};
            8'd5: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd2, 5'd0};
            8'd6: entry = {1'b1, 1'b1, 3'd6, 5'd12, 3'd6, 5'd0, 5'd1};
            8'd9: entry = {1'b1, 1'b0, 3'd0, 5'd1, 3'd3, 5'd7, 5'd0}; // layer 1
            8'd10: entry = {1'b1, 1'b0, 3'd1, 5'd6, 3'd4, 5'd19, 5'd0};
            8'd11: entry = {1'b1, 1'b0, 3'd2, 5'd7, 3'd5, 5'd25, 5'd0};
            8'd12: entry = {1'b1, 1'b0, 3'd3, 5'd14, 3'd2, 5'd0, 5'd0};
            8'd13: entry = {1'b1, 1'b0, 3'd4, 5'd0, 3'd0, 5'd22, 5'd22};
            8'd14: entry = {1'b1, 1'b0, 3'd5, 5'd4, 3'd1, 5'd17, 5'd17};
            8'd15: entry = {1'b1, 1'b0, 3'd6, 5'd8, 3'd6, 5'd12, 5'd12};
            8'd16: entry = {1'b1, 1'b1, 3'd7, 5'd13, 3'd7, 5'd0, 5'd0};
            8'd20: entry = {1'b1, 1'b0, 3'd0, 5'd2, 3'd0, 5'd19, 5'd0}; // layer 2
            8'd21: entry = {1'b1, 1'b0, 3'd1, 5'd10, 3'd1, 5'd24, 5'd0};
            8'd22: entry = {1'b1, 1'b0, 3'd2, 5'd15, 3'd2, 5'd0, 5'd0};
            8'd23: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd3, 5'd11, 5'd11};
            8'd24: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd4, 5'd20, 5'd20};
            8'd25: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd12, 5'd12};
            8'd26: entry = {1'b1, 1'b1, 3'd6, 5'd14, 3'd6, 5'd0, 5'd0};
            8'd30: entry = {1'b1, 1'b0, 3'd0, 5'd3, 3'd3, 5'd11, 5'd0}; // layer 3
            8'd31: entry = {1'b1, 1'b0, 3'd1, 5'd9, 3'd4, 5'd22, 5'd0};
            8'd32: entry = {1'b1, 1'b0, 3'd2, 5'd16, 3'd2, 5'd0, 5'd0};
            8'd33: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd0, 5'd23, 5'd23};
            8'd34: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd1, 5'd10, 5'd10};
            8'd35: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd1, 5'd1};
            8'd36: entry = {1'b1, 1'b1, 3'd6, 5'd15, 3'd6, 5'd0, 5'd0};
            8'd40: entry = {1'b1, 1'b0, 3'd0, 5'd10, 3'd0, 5'd9, 5'd9}; // layer 4
            8'd41: entry = {1'b1, 1'b0, 3'd1, 5'd11, 3'd1, 5'd11, 5'd11};
            8'd42: entry = {1'b1, 1'b0, 3'd2, 5'd17, 3'd2, 5'd0, 5'd0};
            8'd43: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd3, 5'd21, 5'd21};
            8'd44: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd4, 5'd10, 5'd10};
            8'd45: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd2, 5'd2};
            8'd46: entry = {1'b1, 1'b1, 3'd6, 5'd16, 3'd6, 5'd0, 5'd0};
            8'd49: entry = {1'b1, 1'b0, 3'd0, 5'd2, 3'd3, 5'd23, 5'd23}; // layer 5
            8'd50: entry = {1'b1, 1'b0, 3'd1, 5'd3, 3'd4, 5'd1, 5'd1};
            8'd51: entry = {1'b1, 1'b0, 3'd2, 5'd6, 3'd5, 5'd3, 5'd3};
            8'd52: entry = {1'b1, 1'b0, 3'd3, 5'd18, 3'd2, 5'd0, 5'd0};
            8'd53: entry = {1'b1, 1'b0, 3'd4, 5'd0, 3'd0, 5'd1, 5'd1};
            8'd54: entry = {1'b1, 1'b0, 3'd5, 5'd4, 3'd1, 5'd14, 5'd14};
            8'd55: entry = {1'b1, 1'b0, 3'd6, 5'd8, 3'd6, 5'd10, 5'd10};
            8'd56: entry = {1'b1, 1'b1, 3'd7, 5'd17, 3'd7, 5'd0, 5'd0};
            8'd60: entry = {1'b1, 1'b0, 3'd0, 5'd9, 3'd0, 5'd18, 5'd18}; // layer 6
            8'd61: entry = {1'b1, 1'b0, 3'd1, 5'd12, 3'd1, 5'd26, 5'd26};
            8'd62: entry = {1'b1, 1'b0, 3'd2, 5'd19, 3'd2, 5'd0, 5'd0};
            8'd63: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd3, 5'd1, 5'd1};
            8'd64: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd4, 5'd18, 5'd18};
            8'd65: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd24, 5'd24};
            8'd66: entry = {1'b1, 1'b1, 3'd6, 5'd18, 3'd6, 5'd0, 5'd0};
            8'd70: entry = {1'b1, 1'b0, 3'd0, 5'd1, 3'd3, 5'd24, 5'd24}; // layer 7
            8'd71: entry = {1'b1, 1'b0, 3'd1, 5'd6, 3'd4, 5'd5, 5'd5};
            8'd72: entry = {1'b1, 1'b0, 3'd2, 5'd20, 3'd2, 5'd0, 5'd0};
            8'd73: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd0, 5'd15, 5'd15};
            8'd74: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd1, 5'd19, 5'd19};
            8'd75: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd26, 5'd26};
            8'd76: entry = {1'b1, 1'b1, 3'd6, 5'd19, 3'd6, 5'd0, 5'd0};
            8'd80: entry = {1'b1, 1'b0, 3'd0, 5'd3, 3'd0, 5'd15, 5'd15}; // layer 8
            8'd81: entry = {1'b1, 1'b0, 3'd1, 5'd5, 3'd1, 5'd10, 5'd10};
            8'd82: entry = {1'b1, 1'b0, 3'd2, 5'd21, 3'd3, 5'd0, 5'd0};
            8'd83: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd2, 5'd21, 5'd21};
            8'd84: entry = {1'b1, 1'b0, 3'd4, 5'd1, 3'd4, 5'd23, 5'd23};
            8'd85: entry = {1'b1, 1'b0, 3'd5, 5'd4, 3'd5, 5'd22, 5'd22};
            8'd86: entry = {1'b1, 1'b0, 3'd6, 5'd8, 3'd6, 5'd17, 5'd17};
            8'd87: entry = {1'b1, 1'b1, 3'd7, 5'd20, 3'd7, 5'd0, 5'd0};
            8'd91: entry = {1'b1, 1'b0, 3'd0, 5'd10, 3'd2, 5'd21, 5'd21}; // layer 9
            8'd92: entry = {1'b1, 1'b0, 3'd1, 5'd11, 3'd5, 5'd6, 5'd6};
            8'd93: entry = {1'b1, 1'b0, 3'd2, 5'd22, 3'd3, 5'd0, 5'd0};
            8'd94: entry = {1'b1, 1'b0, 3'd3, 5'd0, 3'd4, 5'd4, 5'd4};
            8'd95: entry = {1'b1, 1'b0, 3'd4, 5'd4, 3'd0, 5'd24, 5'd24};
            8'd96: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd1, 5'd17, 5'd17};
            8'd97: entry = {1'b1, 1'b1, 3'd6, 5'd21, 3'd6, 5'd0, 5'd0};
            8'd100: entry = {1'b1, 1'b0, 3'd0, 5'd2, 3'd4, 5'd12, 5'd12}; // layer 10
            8'd101: entry = {1'b1, 1'b0, 3'd1, 5'd5, 3'd0, 5'd8, 5'd8};
            8'd102: entry = {1'b1, 1'b0, 3'd2, 5'd7, 3'd1, 5'd14, 5'd14};
            8'd103: entry = {1'b1, 1'b0, 3'd3, 5'd23, 3'd3, 5'd0, 5'd0};
            8'd104: entry = {1'b1, 1'b0, 3'd4, 5'd0, 3'd2, 5'd14, 5'd14};
            8'd105: entry = {1'b1, 1'b0, 3'd5, 5'd4, 3'd5, 5'd4, 5'd4};
            8'd106: entry = {1'b1, 1'b0, 3'd6, 5'd8, 3'd6, 5'd23, 5'd23};
            8'd107: entry = {1'b1, 1'b1, 3'd7, 5'd22, 3'd7, 5'd0, 5'd0};
            8'd112: entry = {1'b1, 1'b0, 3'd0, 5'd9, 3'd1, 5'd14, 5'd14}; // layer 11
            8'd113: entry = {1'b1, 1'b0, 3'd1, 5'd12, 3'd2, 5'd1, 5'd1};
            8'd114: entry = {1'b1, 1'b0, 3'd2, 5'd0, 3'd3, 5'd5, 5'd5};
            8'd115: entry = {1'b1, 1'b0, 3'd3, 5'd4, 3'd4, 5'd20, 5'd20};
            8'd116: entry = {1'b1, 1'b0, 3'd4, 5'd7, 3'd0, 5'd15, 5'd15};
            8'd117: entry = {1'b1, 1'b0, 3'd5, 5'd8, 3'd5, 5'd16, 5'd16};
            8'd118: entry = {1'b1, 1'b1, 3'd6, 5'd23, 3'd6, 5'd0, 5'd0};
            default: entry = 23'd0;
        endcase
    end

endmodule

// Which column gets its new message in every cycle: {valid, first of the layer, layer, position, column, buffer slot}
module LDPC_ADD_TABLE (
    input [7:0] step,

    output reg [16:0] entry
);

    always @(*) begin
        case(step)
            8'd11: entry = {1'b1, 1'b1, 4'd0, 3'd3, 5'd0, 3'd3}; // layer 0
            8'd12: entry = {1'b1, 1'b0, 4'd0, 3'd4, 5'd4, 3'd4};
            8'd13: entry = {1'b1, 1'b0, 4'd0, 3'd5, 5'd8, 3'd5};
            8'd14: entry = {1'b1, 1'b0, 4'd0, 3'd2, 5'd13, 3'd2};
            8'd15: entry = {1'b1, 1'b0, 4'd0, 3'd0, 5'd5, 3'd0};
            8'd16: entry = {1'b1, 1'b0, 4'd0, 3'd1, 5'd11, 3'd1};
            8'd17: entry = {1'b1, 1'b0, 4'd0, 3'd6, 5'd12, 3'd6};
            8'd21: entry = {1'b1, 1'b1, 4'd1, 3'd4, 5'd0, 3'd0}; // layer 1
            8'd22: entry = {1'b1, 1'b0, 4'd1, 3'd5, 5'd4, 3'd1};
            8'd23: entry = {1'b1, 1'b0, 4'd1, 3'd6, 5'd8, 3'd6};
            8'd24: entry = {1'b1, 1'b0, 4'd1, 3'd3, 5'd14, 3'd2};
            8'd25: entry = {1'b1, 1'b0, 4'd1, 3'd0, 5'd1, 3'd3};
            8'd26: entry = {1'b1, 1'b0, 4'd1, 3'd1, 5'd6, 3'd4};
            8'd27: entry = {1'b1, 1'b0, 4'd1, 3'd2, 5'd7, 3'd5};
            8'd28: entry = {1'b1, 1'b0, 4'd1, 3'd7, 5'd13, 3'd7};
            8'd31: entry = {1'b1, 1'b1, 4'd2, 3'd3, 5'd0, 3'd3}; // layer 2
            8'd32: entry = {1'b1, 1'b0, 4'd2, 3'd4, 5'd4, 3'd4};
            8'd33: entry = {1'b1, 1'b0, 4'd2, 3'd5, 5'd8, 3'd5};
            8'd34: entry = {1'b1, 1'b0, 4'd2, 3'd2, 5'd15, 3'd2};
            8'd35: entry = {1'b1, 1'b0, 4'd2, 3'd0, 5'd2, 3'd0};
            8'd36: entry = {1'b1, 1'b0, 4'd2, 3'd1, 5'd10, 3'd1};
            8'd37: entry = {1'b1, 1'b0, 4'd2, 3'd6, 5'd14, 3'd6};
            8'd41: entry = {1'b1, 1'b1, 4'd3, 3'd3, 5'd0, 3'd0}; // layer 3
            8'd42: entry = {1'b1, 1'b0, 4'd3, 3'd4, 5'd4, 3'd1};
            8'd43: entry = {1'b1, 1'b0, 4'd3, 3'd5, 5'd8, 3'd5};
            8'd44: entry = {1'b1, 1'b0, 4'd3, 3'd2, 5'd16, 3'd2};
            8'd45: entry = {1'b1, 1'b0, 4'd3, 3'd0, 5'd3, 3'd3};
            8'd46: entry = {1'b1, 1'b0, 4'd3, 3'd1, 5'd9, 3'd4};
            8'd47: entry = {1'b1, 1'b0, 4'd3, 3'd6, 5'd15, 3'd6};
            8'd51: entry = {1'b1, 1'b1, 4'd4, 3'd3, 5'd0, 3'd3}; // layer 4
            8'd52: entry = {1'b1, 1'b0, 4'd4, 3'd4, 5'd4, 3'd4};
            8'd53: entry = {1'b1, 1'b0, 4'd4, 3'd5, 5'd8, 3'd5};
            8'd54: entry = {1'b1, 1'b0, 4'd4, 3'd2, 5'd17, 3'd2};
            8'd55: entry = {1'b1, 1'b0, 4'd4, 3'd0, 5'd10, 3'd0};
            8'd56: entry = {1'b1, 1'b0, 4'd4, 3'd1, 5'd11, 3'd1};
            8'd57: entry = {1'b1, 1'b0, 4'd4, 3'd6, 5'd16, 3'd6};
            8'd61: entry = {1'b1, 1'b1, 4'd5, 3'd4, 5'd0, 3'd0}; // layer 5
            8'd62: entry = {1'b1, 1'b0, 4'd5, 3'd5, 5'd4, 3'd1};
            8'd63: entry = {1'b1, 1'b0, 4'd5, 3'd6, 5'd8, 3'd6};
            8'd64: entry = {1'b1, 1'b0, 4'd5, 3'd3, 5'd18, 3'd2};
            8'd65: entry = {1'b1, 1'b0, 4'd5, 3'd0, 5'd2, 3'd3};
            8'd66: entry = {1'b1, 1'b0, 4'd5, 3'd1, 5'd3, 3'd4};
            8'd67: entry = {1'b1, 1'b0, 4'd5, 3'd2, 5'd6, 3'd5};
            8'd68: entry = {1'b1, 1'b0, 4'd5, 3'd7, 5'd17, 3'd7};
            8'd71: entry = {1'b1, 1'b1, 4'd6, 3'd3, 5'd0, 3'd3}; // layer 6
            8'd72: entry = {1'b1, 1'b0, 4'd6, 3'd4, 5'd4, 3'd4};
            8'd73: entry = {1'b1, 1'b0, 4'd6, 3'd5, 5'd8, 3'd5};
            8'd74: entry = {1'b1, 1'b0, 4'd6, 3'd2, 5'd19, 3'd2};
            8'd75: entry = {1'b1, 1'b0, 4'd6, 3'd0, 5'd9, 3'd0};
            8'd76: entry = {1'b1, 1'b0, 4'd6, 3'd1, 5'd12, 3'd1};
            8'd77: entry = {1'b1, 1'b0, 4'd6, 3'd6, 5'd18, 3'd6};
            8'd81: entry = {1'b1, 1'b1, 4'd7, 3'd3, 5'd0, 3'd0}; // layer 7
            8'd82: entry = {1'b1, 1'b0, 4'd7, 3'd0, 5'd1, 3'd3};
            8'd83: entry = {1'b1, 1'b0, 4'd7, 3'd4, 5'd4, 3'd1};
            8'd84: entry = {1'b1, 1'b0, 4'd7, 3'd5, 5'd8, 3'd5};
            8'd85: entry = {1'b1, 1'b0, 4'd7, 3'd2, 5'd20, 3'd2};
            8'd86: entry = {1'b1, 1'b0, 4'd7, 3'd1, 5'd6, 3'd4};
            8'd87: entry = {1'b1, 1'b0, 4'd7, 3'd6, 5'd19, 3'd6};
            8'd92: entry = {1'b1, 1'b1, 4'd8, 3'd3, 5'd0, 3'd2}; // layer 8
            8'd93: entry = {1'b1, 1'b0, 4'd8, 3'd5, 5'd4, 3'd5};
            8'd94: entry = {1'b1, 1'b0, 4'd8, 3'd6, 5'd8, 3'd6};
            8'd95: entry = {1'b1, 1'b0, 4'd8, 3'd2, 5'd21, 3'd3};
            8'd96: entry = {1'b1, 1'b0, 4'd8, 3'd4, 5'd1, 3'd4};
            8'd97: entry = {1'b1, 1'b0, 4'd8, 3'd0, 5'd3, 3'd0};
            8'd98: entry = {1'b1, 1'b0, 4'd8, 3'd1, 5'd5, 3'd1};
            8'd99: entry = {1'b1, 1'b0, 4'd8, 3'd7, 5'd20, 3'd7};
            8'd102: entry = {1'b1, 1'b1, 4'd9, 3'd3, 5'd0, 3'd4}; // layer 9
            8'd103: entry = {1'b1, 1'b0, 4'd9, 3'd4, 5'd4, 3'd0};
            8'd104: entry = {1'b1, 1'b0, 4'd9, 3'd5, 5'd8, 3'd1};
            8'd105: entry = {1'b1, 1'b0, 4'd9, 3'd2, 5'd22, 3'd3};
            8'd106: entry = {1'b1, 1'b0, 4'd9, 3'd0, 5'd10, 3'd2};
            8'd107: entry = {1'b1, 1'b0, 4'd9, 3'd1, 5'd11, 3'd5};
            8'd108: entry = {1'b1, 1'b0, 4'd9, 3'd6, 5'd21, 3'd6};
            8'd112: entry = {1'b1, 1'b1, 4'd10, 3'd4, 5'd0, 3'd2}; // layer 10
            8'd113: entry = {1'b1, 1'b0, 4'd10, 3'd5, 5'd4, 3'd5};
            8'd114: entry = {1'b1, 1'b0, 4'd10, 3'd2, 5'd7, 3'd1};
            8'd115: entry = {1'b1, 1'b0, 4'd10, 3'd6, 5'd8, 3'd6};
            8'd116: entry = {1'b1, 1'b0, 4'd10, 3'd3, 5'd23, 3'd3};
            8'd117: entry = {1'b1, 1'b0, 4'd10, 3'd0, 5'd2, 3'd4};
            8'd118: entry = {1'b1, 1'b0, 4'd10, 3'd1, 5'd5, 3'd0};
            8'd119: entry = {1'b1, 1'b0, 4'd10, 3'd7, 5'd22, 3'd7};
            8'd123: entry = {1'b1, 1'b1, 4'd11, 3'd2, 5'd0, 3'd3}; // layer 11
            8'd124: entry = {1'b1, 1'b0, 4'd11, 3'd3, 5'd4, 3'd4};
            8'd125: entry = {1'b1, 1'b0, 4'd11, 3'd5, 5'd8, 3'd5};
            8'd126: entry = {1'b1, 1'b0, 4'd11, 3'd1, 5'd12, 3'd2};
            8'd127: entry = {1'b1, 1'b0, 4'd11, 3'd4, 5'd7, 3'd0};
            8'd128: entry = {1'b1, 1'b0, 4'd11, 3'd0, 5'd9, 3'd1};
            8'd129: entry = {1'b1, 1'b0, 4'd11, 3'd6, 5'd23, 3'd6};
            default: entry = 17'd0;
        endcase
    end

endmodule

// When the old messages of a layer are read: {valid, layer}
module LDPC_FETCH_TABLE (
    input [7:0] step,

    output reg [4:0] entry
);

    always @(*) begin
        case(step)
            8'd8: entry = {1'b1, 4'd1};
            8'd19: entry = {1'b1, 4'd2};
            8'd29: entry = {1'b1, 4'd3};
            8'd39: entry = {1'b1, 4'd4};
            8'd48: entry = {1'b1, 4'd5};
            8'd59: entry = {1'b1, 4'd6};
            8'd69: entry = {1'b1, 4'd7};
            8'd79: entry = {1'b1, 4'd8};
            8'd90: entry = {1'b1, 4'd9};
            8'd99: entry = {1'b1, 4'd10};
            8'd111: entry = {1'b1, 4'd11};
            8'd130: entry = {1'b1, 4'd0};
            default: entry = 5'd0;
        endcase
    end

endmodule
