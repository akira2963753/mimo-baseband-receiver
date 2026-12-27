/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    MIMO_DET.v
* Project:      MIMO Baseband Receiver
* Module:       MIMO_DET
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/
// 4x4 16-PSK Best-First (L2) detector. Bit-exact to 02_fxp/fxp_models/detector_fxp.py.
//
// Six vectors share a ring of six stages. One trip around the ring is a lap: from a node down to a complete answer.
//     Stage 1: z of layer 2 and error of layer 3, for two symbols of layer 3
//     Stage 2: nearest layer 2 symbol and z of layer 1, distances of layer 3
//     Stage 3: nearest layer 1 symbol, distances of layer 2
//     Stage 4: the better one of the two goes on, z of layer 0
//     Stage 5: nearest layer 0 symbol, distances of layer 1, nodes that stay open in layer 3
//     Stage 6: distance of the answer, comparison with the best one, kind of the next lap
// z of a layer is y minus r x of the layers above it. An error is z - r x, and its square is added one stage later.
// Layers are numbered as in the SPEC: layer 3 is searched first, layer 0 last.
//
// The vector of a slot, y and R, does not move. R times the symbols is worked out again in every lap, two cycles before the
// stage that needs it. This takes less memory than a table per slot.
// The small modules at the end of this file do the arithmetic.
module MIMO_DET (
    input clk,
    input rst_n,
    input in_valid,
    input [6:0] in_k,
    input [39:0] in_y_re, // S3.6, layer i in [10*i +: 10]
    input [39:0] in_y_im,
    input [35:0] in_r_diag, // S2.6, layer i in [9*i +: 9], never negative
    input [53:0] in_r_re, // S2.6, r01, r02, r03, r12, r13, r23 from the lowest bits up
    input [53:0] in_r_im,
    input [6:0] in_margin, // U1.6

    output in_ready,
    output reg out_valid,
    output reg [6:0] out_k,
    output reg [15:0] out_x, // layer i in [4*i +: 4]
    output reg [6:0] out_ped, // U1.6
    output reg [111:0] out_other // U1.6, layer i, bit b (0: MSB) in [7*(4*i + b) +: 7]
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // What a slot does in this lap
    localparam [2:0] EMPTY = 3'd0;
    localparam [2:0] LOAD = 3'd1; // takes a new vector, this lap only gives time to read R
    localparam [2:0] PAIR = 3'd2; // the next two symbols of layer 3
    localparam [2:0] LAYER2 = 3'd3; // the next symbol of layer 2 on the last path
    localparam [2:0] LAYER1 = 3'd4; // the second symbol of layer 1 on the last path
    localparam [2:0] DONE = 3'd5; // the search has ended, but an older vector is not out yet

    localparam [6:0] NONE = 7'd127; // largest distance, also "no node"
    localparam [6:0] LAST_LAP = 7'd127; // 128 laps
    localparam [2:0] LAST_SLOT = 3'd5;

    genvar i;
    integer s;

    // Input buffer
    reg front_valid;
    reg [6:0] front_k;
    reg [39:0] front_y_re, front_y_im;
    reg [35:0] front_r_diag;
    reg [53:0] front_r_re, front_r_im;
    reg [6:0] front_margin;
    wire [23:0] front_size;
    wire [24:0] front_fold;
    wire [3:0] front_first3;
    wire front_down3;

    // Slots
    reg [2:0] slot [1:6]; // index = stage: the slot that is in it
    reg [2:0] load_slot, out_slot; // slots are filled and emptied in turn, so the order never changes
    reg [6:0] slot_k [0:5];
    reg [39:0] slot_y_re [0:5];
    reg [39:0] slot_y_im [0:5];
    reg [35:0] slot_r_diag [0:5];
    reg [53:0] slot_r_re [0:5];
    reg [53:0] slot_r_im [0:5];
    reg [6:0] slot_margin [0:5];

    // Operands, read ahead of the stage that needs them
    reg [7:0] read_diag [0:3];
    reg [53:0] read_r_re, read_r_im;
    wire [35:0] diag [0:3];
    wire [47:0] product_re [0:5];
    wire [47:0] product_im [0:5];
    reg [11:0] y_re [0:3];
    reg [11:0] y_im [0:3];

    // State that goes around the ring, index = stage
    reg [2:0] kind [1:6];
    reg first [1:6]; // no answer yet
    reg [6:0] laps [1:6];
    reg [3:0] first3 [1:6]; // layer 3: nearest symbol, and the side of the second nearest one
    reg down3 [1:6];
    reg [3:0] position3 [1:6]; // place of the next pair in the list of layer 3
    reg skip_b [1:6]; // the second symbol of this pair has been used already
    reg [6:0] open3 [1:6]; // smallest distance of a layer 3 node that is still open
    reg [3:0] first2 [1:6];
    reg down2 [1:6];
    reg [2:0] position2 [1:6];
    reg [6:0] leaf [2:6]; // distance of the best answer
    reg [6:0] limit [2:6]; // leaf + margin, nodes below it are worth a lap
    reg [15:0] best_x [1:6];
    reg [111:0] other [1:6]; // smallest distance with the opposite value of a bit, like out_other

    // Stage 1. What depends on the last decision of stage 6 is chosen here, behind the register.
    reg [3:0] s1_x3; // last path
    reg [3:0] pair_a, pair_b;
    reg s1_better;
    reg [6:0] s1_new_leaf, s1_old_leaf;
    reg [6:0] s1_margin;
    reg [6:0] s1_next_distance1, s1_next_distance2;
    wire s1_load, s1_pair;
    wire [2:0] s1_kind;
    wire [2:0] s1_position2;
    wire [3:0] s1_x2;
    wire [3:0] s1_lane_x3 [0:1];
    wire [6:0] s1_leaf;
    wire [7:0] s1_limit;
    wire [11:0] s1_term_re [0:1];
    wire [11:0] s1_term_im [0:1];
    wire [11:0] s1_z_re [0:1];
    wire [11:0] s1_z_im [0:1];
    wire [23:0] s1_size [0:1];
    wire [24:0] s1_fold [0:1];
    wire [14:0] s1_error [0:1];

    // Stage 2, lane a = 0, lane b = 1
    reg [3:0] s2_x3 [0:1];
    reg [24:0] s2_fold [0:1];
    reg [14:0] s2_error3 [0:1];
    reg [11:0] s2_next_z_re, s2_next_z_im;
    reg [35:0] s2_diag3;
    reg [3:0] s2_x2, s2_next_x;
    reg s2_next_end;
    reg [6:0] s2_path_distance;
    wire s2_pair;
    wire [3:0] s2_nearest [0:1];
    wire s2_down [0:1];
    wire [14:0] s2_error [0:1];
    wire [14:0] s2_second_error [0:1];
    wire [6:0] s2_distance3 [0:1];
    wire [3:0] s2_lane_x2 [0:1];
    wire [11:0] s2_term3_re [0:1];
    wire [11:0] s2_term3_im [0:1];
    wire [11:0] s2_term2_re [0:1];
    wire [11:0] s2_term2_im [0:1];
    wire [11:0] s2_z_re [0:1];
    wire [11:0] s2_z_im [0:1];
    wire [23:0] s2_size [0:1];
    wire [14:0] s2_next_error;

    // Stage 3
    reg [3:0] s3_x3 [0:1];
    reg [3:0] s3_x2 [0:1];
    reg s3_down2 [0:1];
    reg [23:0] s3_size [0:1];
    reg [14:0] s3_error2 [0:1];
    reg [14:0] s3_second_error2 [0:1];
    reg [6:0] s3_distance3 [0:1];
    reg [14:0] s3_next_error;
    reg [6:0] s3_path_distance;
    wire s3_pair;
    wire [24:0] s3_fold [0:1];
    wire [3:0] s3_nearest [0:1];
    wire s3_down [0:1];
    wire [3:0] s3_second [0:1];
    wire [14:0] s3_error [0:1];
    wire [14:0] s3_second_error [0:1];
    wire [6:0] s3_sum [0:1];
    wire [6:0] s3_distance2 [0:1];
    wire [6:0] s3_next_sum;
    wire [11:0] s3_term3_re [0:1];
    wire [11:0] s3_term3_im [0:1];
    wire [11:0] s3_term2_re [0:1];
    wire [11:0] s3_term2_im [0:1];

    // Stage 4
    reg [3:0] s4_x3 [0:1];
    reg [3:0] s4_x2 [0:1];
    reg [3:0] s4_x1 [0:1];
    reg s4_down2 [0:1];
    reg [11:0] s4_row_re [0:1]; // z of layer 0 without the term of layer 1
    reg [11:0] s4_row_im [0:1];
    reg [14:0] s4_error1 [0:1];
    reg [14:0] s4_second_error1 [0:1];
    reg [14:0] s4_second_error2 [0:1];
    reg [6:0] s4_distance3 [0:1];
    reg [6:0] s4_distance2 [0:1];
    reg [6:0] s4_next_distance;
    wire s4_choose_b;
    wire [11:0] s4_term_re, s4_term_im;
    wire [11:0] s4_z_re, s4_z_im;
    wire [23:0] s4_size;

    // Stage 5
    reg [3:0] s5_x3, s5_x2, s5_x1;
    reg [23:0] s5_size;
    reg [14:0] s5_error1, s5_second_error1, s5_second_error2;
    reg [6:0] s5_distance3, s5_distance2, s5_other_distance2, s5_next_distance;
    reg s5_choose_b;
    wire s5_pair, s5_layer1, s5_search, s5_go, s5_keep;
    wire [6:0] s5_waiting;
    wire [24:0] s5_fold;
    wire [3:0] s5_x0;
    wire [14:0] s5_error;
    wire [6:0] s5_sum, s5_second_sum, s5_sibling_sum;

    // Stage 6
    reg [15:0] s6_x;
    reg [14:0] s6_error;
    reg [6:0] s6_distance1;
    reg [6:0] s6_next_distance [1:2]; // next node of layer 1 and of layer 2
    reg s6_go;
    reg [6:0] s6_margin;
    wire [6:0] s6_square;
    wire [6:0] s6_leaf;
    wire signed [7:0] s6_leaf_gap;
    wire [6:0] s6_node [1:3];
    wire signed [8:0] s6_node_gap [1:3];
    wire [3:1] s6_below;
    wire s6_search, s6_better, s6_finish, s6_leave;
    wire [3:1] s6_more;
    wire [15:0] s6_differ;

    // Distances for the LLRs, one cycle after stage 6
    reg leave;
    reg other_update;
    reg [15:0] other_differ; // bits that differ between the new answer and the best one
    wire [6:0] other_distance;
    wire [111:0] next_other;

    // Symbol number position of the list of a layer: first, then by turns on both sides of it
    function [3:0] list_symbol;
        input [3:0] list_first;
        input list_down;
        input [3:0] position;
        reg [3:0] distance;
        begin
            distance = {1'b0, position[3:1]} + {3'd0, position[0]};
            list_symbol = (position[0] ^ list_down)? list_first + distance : list_first - distance;
        end
    endfunction

    // 2 LSB make up for the bits that are cut in the four layers
    function [6:0] final_distance;
        input [6:0] distance;
        final_distance = (distance >= 7'd125)? NONE : distance + 7'd2;
    endfunction

    function [2:0] next_slot;
        input [2:0] number;
        next_slot = (number == LAST_SLOT)? 3'd0 : number + 3'd1;
    endfunction

    //=============================================================
    //                        Input Buffer
    //=============================================================
    assign in_ready = ~front_valid;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) front_valid <= 1'b0;
        else if(in_ready) front_valid <= in_valid;
        else if(s1_load) front_valid <= 1'b0;
    end

    always @(posedge clk) begin
        if(in_ready) begin
            front_k <= in_k;
            front_y_re <= in_y_re;
            front_y_im <= in_y_im;
            front_r_diag <= in_r_diag;
            front_r_re <= in_r_re;
            front_r_im <= in_r_im;
            front_margin <= in_margin;
        end
    end

    // y of layer 3 has nothing to subtract, so its list of symbols is known before the search
    DET_SIZE u_front_size (
        .in_re({front_y_re[39:30], 2'b00}),
        .in_im({front_y_im[39:30], 2'b00}),
        .out_size(front_size)
    );
    DET_SORT u_front_sort (
        .in_size(front_size),
        .out_fold(front_fold)
    );
    DET_SECTOR u_front_sector (
        .in_fold(front_fold),
        .out_part(),
        .out_k(front_first3),
        .out_down(front_down3)
    );

    //=============================================================
    //                            Slots
    //=============================================================
    assign s1_load = front_valid && (kind[1] == EMPTY) && (slot[1] == load_slot);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            slot[1] <= 3'd0;
            for(s = 2; s <= 6; s = s + 1) slot[s] <= 3'd7 - s[2:0];
            load_slot <= 3'd0;
            out_slot <= 3'd0;
        end
        else begin
            slot[1] <= slot[6];
            for(s = 2; s <= 6; s = s + 1) slot[s] <= slot[s-1];
            if(s1_load) load_slot <= next_slot(load_slot);
            if(s6_leave) out_slot <= next_slot(out_slot);
        end
    end

    always @(posedge clk) begin
        if(s1_load) begin
            slot_k[slot[1]] <= front_k;
            slot_y_re[slot[1]] <= front_y_re;
            slot_y_im[slot[1]] <= front_y_im;
            slot_r_diag[slot[1]] <= front_r_diag;
            slot_r_re[slot[1]] <= front_r_re;
            slot_r_im[slot[1]] <= front_r_im;
            slot_margin[slot[1]] <= front_margin;
        end
    end

    //=============================================================
    //                          Operands
    //=============================================================
    // R passes two registers, so it is read two cycles before the stage that uses it. Used in
    //     stage 1: r23, diagonal of layer 3
    //     stage 2: r12, r13, diagonal of layer 2
    //     stage 3: r02, r03, diagonal of layer 1
    //     stage 4: r01
    //     stage 5: diagonal of layer 0
    always @(posedge clk) begin
        read_diag[0] <= slot_r_diag[slot[3]][7:0];
        read_diag[1] <= slot_r_diag[slot[1]][16:9];
        read_diag[2] <= slot_r_diag[slot[6]][25:18];
        read_diag[3] <= slot_r_diag[slot[5]][34:27];
        read_r_re[8:0] <= slot_r_re[slot[2]][8:0];
        read_r_re[26:9] <= slot_r_re[slot[1]][26:9];
        read_r_re[44:27] <= slot_r_re[slot[6]][44:27];
        read_r_re[53:45] <= slot_r_re[slot[5]][53:45];
        read_r_im[8:0] <= slot_r_im[slot[2]][8:0];
        read_r_im[26:9] <= slot_r_im[slot[1]][26:9];
        read_r_im[44:27] <= slot_r_im[slot[6]][44:27];
        read_r_im[53:45] <= slot_r_im[slot[5]][53:45];
    end

    // y needs no arithmetic, so it passes only one. It is used in stage 1 (layers 2 and 3), 2 (layer 1) and 3 (layer 0).
    always @(posedge clk) begin
        y_re[0] <= {slot_y_re[slot[2]][9:0], 2'b00};
        y_im[0] <= {slot_y_im[slot[2]][9:0], 2'b00};
        y_re[1] <= {slot_y_re[slot[1]][19:10], 2'b00};
        y_im[1] <= {slot_y_im[slot[1]][19:10], 2'b00};
        y_re[2] <= {slot_y_re[slot[6]][29:20], 2'b00};
        y_im[2] <= {slot_y_im[slot[6]][29:20], 2'b00};
        y_re[3] <= {slot_y_re[slot[6]][39:30], 2'b00};
        y_im[3] <= {slot_y_im[slot[6]][39:30], 2'b00};
    end

    generate
        for(i = 0; i < 4; i = i + 1) begin : LAYER
            DET_SCALE u_scale (
                .clk(clk),
                .in_r(read_diag[i]),
                .out_r(diag[i])
            );
        end

        for(i = 0; i < 6; i = i + 1) begin : ENTRY
            DET_PRODUCT u_product (
                .clk(clk),
                .in_re(read_r_re[9*i +: 9]),
                .in_im(read_r_im[9*i +: 9]),
                .out_re(product_re[i]),
                .out_im(product_im[i])
            );
        end
    endgenerate

    //=============================================================
    //                State That Is Only Passed On
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) for(s = 2; s <= 6; s = s + 1) kind[s] <= EMPTY;
        else begin
            kind[2] <= s1_kind;
            for(s = 3; s <= 6; s = s + 1) kind[s] <= kind[s-1];
        end
    end

    always @(posedge clk) begin
        first[2] <= first[1] | s1_load;
        laps[2] <= (s1_load)? 7'd0 : laps[1];
        first3[2] <= (s1_load)? front_first3 : first3[1];
        down3[2] <= (s1_load)? front_down3 : down3[1];
        leaf[2] <= s1_leaf;
        limit[2] <= s1_limit[6:0] | {7{s1_limit[7]}};
        best_x[2] <= best_x[1];
        other[2] <= next_other;
        for(s = 3; s <= 6; s = s + 1) begin
            first[s] <= first[s-1];
            laps[s] <= laps[s-1];
            first3[s] <= first3[s-1];
            down3[s] <= down3[s-1];
            leaf[s] <= leaf[s-1];
            limit[s] <= limit[s-1];
            best_x[s] <= best_x[s-1];
            other[s] <= other[s-1];
        end

        // Stage 5 changes the first three, stage 4 the last three
        position3[2] <= position3[1] & {4{~s1_load}};
        skip_b[2] <= skip_b[1] & ~s1_load;
        open3[2] <= open3[1] | {7{s1_load}};
        first2[2] <= first2[1];
        down2[2] <= down2[1];
        position2[2] <= s1_position2 & {3{~s1_pair}};
        for(s = 3; s <= 5; s = s + 1) begin
            position3[s] <= position3[s-1];
            skip_b[s] <= skip_b[s-1];
            open3[s] <= open3[s-1];
            position2[s] <= position2[s-1];
        end
        position2[6] <= position2[5];
        for(s = 3; s <= 4; s = s + 1) begin
            first2[s] <= first2[s-1];
            down2[s] <= down2[s-1];
        end
        first2[6] <= first2[5];
        down2[6] <= down2[5];
    end

    //=============================================================
    //          Stage 1: z of Layer 2, Errors of Layer 3
    //=============================================================
    // Lane a is also used by the laps that stay on the last path
    assign s1_kind = (s1_load)? LOAD : kind[1];
    assign s1_pair = (kind[1] == PAIR);
    assign s1_lane_x3[0] = (s1_pair)? pair_a : s1_x3;
    assign s1_lane_x3[1] = pair_b;
    assign s1_position2 = position2[1] + {2'd0, kind[1] == LAYER2};
    assign s1_x2 = list_symbol(first2[1], down2[1], {1'b0, s1_position2});

    assign s1_leaf = ((s1_better)? s1_new_leaf : s1_old_leaf) | {7{s1_load}};
    assign s1_limit = {1'b0, s1_leaf} + {1'b0, s1_margin};

    generate
        for(i = 0; i < 2; i = i + 1) begin : STAGE_1
            DET_TERM u_term23 (
                .in_re(product_re[5]),
                .in_im(product_im[5]),
                .in_k(s1_lane_x3[i]),
                .out_re(s1_term_re[i]),
                .out_im(s1_term_im[i])
            );
            assign s1_z_re[i] = y_re[2] + s1_term_re[i];
            assign s1_z_im[i] = y_im[2] + s1_term_im[i];
            DET_SIZE u_size2 (
                .in_re(s1_z_re[i]),
                .in_im(s1_z_im[i]),
                .out_size(s1_size[i])
            );
            DET_SORT u_sort2 (
                .in_size(s1_size[i]),
                .out_fold(s1_fold[i])
            );

            DET_ERROR u_error3 (
                .in_re(y_re[3]),
                .in_im(y_im[3]),
                .in_diag(diag[3]),
                .in_k(s1_lane_x3[i]),
                .out_error(s1_error[i])
            );

            always @(posedge clk) begin
                s2_x3[i] <= s1_lane_x3[i];
                s2_fold[i] <= s1_fold[i];
                s2_error3[i] <= s1_error[i];
            end
        end
    endgenerate

    always @(posedge clk) begin
        s2_diag3 <= diag[3];
        s2_x2 <= s1_x2;
        s2_path_distance <= (kind[1] == LAYER1)? s1_next_distance1 : s1_next_distance2;
        // The node after the ones of this lap: layer 3 after a pair, otherwise layer 2
        if(s1_pair) begin
            s2_next_z_re <= y_re[3];
            s2_next_z_im <= y_im[3];
            s2_next_x <= list_symbol(first3[1], down3[1], position3[1] + 4'd2);
        end
        else begin
            s2_next_z_re <= s1_z_re[0];
            s2_next_z_im <= s1_z_im[0];
            s2_next_x <= list_symbol(first2[1], down2[1], {1'b0, s1_position2} + 4'd1);
        end
        s2_next_end <= (s1_pair)? (position3[1] >= 4'd14) : (s1_position2 == 3'd7);
    end

    //=============================================================
    //     Stage 2: Nearest Layer 2 Symbol, Layer 3 Distances
    //=============================================================
    assign s2_pair = (kind[2] == PAIR);
    assign s2_lane_x2[0] = (s2_pair)? s2_nearest[0] : s2_x2;
    assign s2_lane_x2[1] = s2_nearest[1];

    generate
        for(i = 0; i < 2; i = i + 1) begin : STAGE_2
            DET_DISTANCE u_distance3 (
                .in_error(s2_error3[i]),
                .in_distance(7'd0),
                .out_distance(s2_distance3[i])
            );

            DET_NEAREST u_nearest2 (
                .in_fold(s2_fold[i]),
                .in_diag(diag[2]),
                .out_k(s2_nearest[i]),
                .out_down(s2_down[i]),
                .out_error(s2_error[i]),
                .out_second_error(s2_second_error[i])
            );

            DET_TERM u_term13 (
                .in_re(product_re[4]),
                .in_im(product_im[4]),
                .in_k(s2_x3[i]),
                .out_re(s2_term3_re[i]),
                .out_im(s2_term3_im[i])
            );
            DET_TERM u_term12 (
                .in_re(product_re[3]),
                .in_im(product_im[3]),
                .in_k(s2_lane_x2[i]),
                .out_re(s2_term2_re[i]),
                .out_im(s2_term2_im[i])
            );
            // + 1: the two terms bring two half LSBs
            assign s2_z_re[i] = (y_re[1] + s2_term3_re[i] + 12'd1) + s2_term2_re[i];
            assign s2_z_im[i] = (y_im[1] + s2_term3_im[i] + 12'd1) + s2_term2_im[i];
            DET_SIZE u_size1 (
                .in_re(s2_z_re[i]),
                .in_im(s2_z_im[i]),
                .out_size(s2_size[i])
            );

            always @(posedge clk) begin
                s3_x3[i] <= s2_x3[i];
                s3_x2[i] <= s2_lane_x2[i];
                s3_down2[i] <= s2_down[i];
                s3_size[i] <= s2_size[i];
                s3_error2[i] <= s2_error[i];
                s3_second_error2[i] <= s2_second_error[i];
                s3_distance3[i] <= s2_distance3[i];
            end
        end
    endgenerate

    DET_ERROR u_next_error (
        .in_re(s2_next_z_re),
        .in_im(s2_next_z_im),
        .in_diag((s2_pair)? s2_diag3 : diag[2]),
        .in_k(s2_next_x),
        .out_error(s2_next_error)
    );

    always @(posedge clk) begin
        s3_next_error <= {s2_next_error[14] | s2_next_end, s2_next_error[13:0]};
        s3_path_distance <= s2_path_distance;
    end

    //=============================================================
    //     Stage 3: Nearest Layer 1 Symbol, Layer 2 Distances
    //=============================================================
    assign s3_pair = (kind[3] == PAIR);
    assign s3_distance2[0] = (s3_pair)? s3_sum[0] : s3_path_distance;
    // The list of layer 3 has 16 symbols, at position 15 there is no second one
    assign s3_distance2[1] = s3_sum[1] | {7{~s3_pair | skip_b[3] | (position3[3] == 4'd15)}};

    generate
        for(i = 0; i < 2; i = i + 1) begin : STAGE_3
            DET_DISTANCE u_distance2 (
                .in_error(s3_error2[i]),
                .in_distance(s3_distance3[i]),
                .out_distance(s3_sum[i])
            );

            DET_SORT u_sort1 (
                .in_size(s3_size[i]),
                .out_fold(s3_fold[i])
            );
            DET_NEAREST u_nearest1 (
                .in_fold(s3_fold[i]),
                .in_diag(diag[1]),
                .out_k(s3_nearest[i]),
                .out_down(s3_down[i]),
                .out_error(s3_error[i]),
                .out_second_error(s3_second_error[i])
            );
            assign s3_second[i] = (s3_down[i])? s3_nearest[i] - 4'd1 : s3_nearest[i] + 4'd1;

            DET_TERM u_term03 (
                .in_re(product_re[2]),
                .in_im(product_im[2]),
                .in_k(s3_x3[i]),
                .out_re(s3_term3_re[i]),
                .out_im(s3_term3_im[i])
            );
            DET_TERM u_term02 (
                .in_re(product_re[1]),
                .in_im(product_im[1]),
                .in_k(s3_x2[i]),
                .out_re(s3_term2_re[i]),
                .out_im(s3_term2_im[i])
            );

            always @(posedge clk) begin
                s4_x3[i] <= s3_x3[i];
                s4_x2[i] <= s3_x2[i];
                s4_x1[i] <= (kind[3] == LAYER1)? s3_second[i] : s3_nearest[i];
                s4_down2[i] <= s3_down2[i];
                // + 2: the three terms of layer 0 bring three half LSBs, and z has one itself
                s4_row_re[i] <= y_re[0] + s3_term3_re[i] + s3_term2_re[i] + 12'd2;
                s4_row_im[i] <= y_im[0] + s3_term3_im[i] + s3_term2_im[i] + 12'd2;
                s4_error1[i] <= s3_error[i];
                s4_second_error1[i] <= s3_second_error[i];
                s4_second_error2[i] <= s3_second_error2[i];
                s4_distance3[i] <= s3_distance3[i];
                s4_distance2[i] <= s3_distance2[i];
            end
        end
    endgenerate

    DET_DISTANCE u_next_distance (
        .in_error(s3_next_error),
        .in_distance(s3_distance3[0] & {7{~s3_pair}}),
        .out_distance(s3_next_sum)
    );

    always @(posedge clk) s4_next_distance <= s3_next_sum;

    //=============================================================
    //          Stage 4: Choice of the Lane, z of Layer 0
    //=============================================================
    // Only a pair has a second lane, in all other laps its distance is NONE
    assign s4_choose_b = (s4_distance2[1] < s4_distance2[0]);

    DET_TERM u_term01 (
        .in_re(product_re[0]),
        .in_im(product_im[0]),
        .in_k(s4_x1[s4_choose_b]),
        .out_re(s4_term_re),
        .out_im(s4_term_im)
    );
    assign s4_z_re = s4_row_re[s4_choose_b] + s4_term_re;
    assign s4_z_im = s4_row_im[s4_choose_b] + s4_term_im;
    DET_SIZE u_size0 (
        .in_re(s4_z_re),
        .in_im(s4_z_im),
        .out_size(s4_size)
    );

    always @(posedge clk) begin
        s5_choose_b <= s4_choose_b;
        s5_x3 <= s4_x3[s4_choose_b];
        s5_x2 <= s4_x2[s4_choose_b];
        s5_x1 <= s4_x1[s4_choose_b];
        s5_size <= s4_size;
        s5_error1 <= s4_error1[s4_choose_b];
        s5_second_error1 <= s4_second_error1[s4_choose_b];
        s5_second_error2 <= s4_second_error2[s4_choose_b];
        s5_distance3 <= s4_distance3[s4_choose_b];
        s5_distance2 <= s4_distance2[s4_choose_b];
        s5_other_distance2 <= s4_distance2[~s4_choose_b];
        s5_next_distance <= s4_next_distance;

        // A pair starts a new list of layer 2, at its nearest symbol
        first2[5] <= (kind[4] == PAIR)? s4_x2[s4_choose_b] : first2[4];
        down2[5] <= (kind[4] == PAIR)? s4_down2[s4_choose_b] : down2[4];
    end

    //=============================================================
    //     Stage 5: Nearest Layer 0 Symbol, Layer 1 Distances
    //=============================================================
    assign s5_pair = (kind[5] == PAIR);
    assign s5_layer1 = (kind[5] == LAYER1);
    assign s5_search = s5_pair | s5_layer1 | (kind[5] == LAYER2);
    assign s5_go = s5_search & (first[5] | ~s5_pair | (s5_distance2 < limit[5]));

    // The symbol of the pair that was not chosen stays in the list as long as it is worth a lap
    assign s5_keep = (s5_other_distance2 < limit[5]);
    assign s5_waiting = s5_other_distance2 | {7{~s5_keep}};

    DET_SORT u_sort0 (
        .in_size(s5_size),
        .out_fold(s5_fold)
    );
    DET_NEAREST #(.FINE(1)) u_nearest0 (
        .in_fold(s5_fold),
        .in_diag(diag[0]),
        .out_k(s5_x0),
        .out_down(),
        .out_error(s5_error),
        .out_second_error()
    );
    DET_DISTANCE u_distance1 (
        .in_error(s5_error1),
        .in_distance(s5_distance2),
        .out_distance(s5_sum)
    );
    DET_DISTANCE u_second_distance1 (
        .in_error(s5_second_error1),
        .in_distance(s5_distance2),
        .out_distance(s5_second_sum)
    );
    DET_DISTANCE u_second_distance2 (
        .in_error(s5_second_error2),
        .in_distance(s5_distance3),
        .out_distance(s5_sibling_sum)
    );

    always @(posedge clk) begin
        s6_x <= {s5_x3, s5_x2, s5_x1, s5_x0};
        s6_error <= s5_error;
        // A lap of kind LAYER1 brings the distance of its layer 1 node along
        s6_distance1 <= (s5_layer1)? s5_distance2 : s5_sum;
        s6_next_distance[1] <= s5_second_sum;
        s6_next_distance[2] <= (s5_pair)? s5_sibling_sum : s5_next_distance;
        s6_go <= s5_go;
        s6_margin <= slot_margin[slot[5]];

        if(!s5_pair) begin
            position3[6] <= position3[5];
            skip_b[6] <= skip_b[5];
            open3[6] <= open3[5];
        end
        else begin
            // Next pair: the two after this one, or the symbol that waits and its partner
            position3[6] <= position3[5] + {2'd0, ~s5_keep, s5_keep & ~s5_choose_b};
            skip_b[6] <= s5_keep & s5_choose_b;
            open3[6] <= (s5_waiting < s5_next_distance)? s5_waiting : s5_next_distance;
        end
    end

    //=============================================================
    //             Stage 6: Layer 0 Distance, Next Lap
    //=============================================================
    DET_SQUARE u_square0 (
        .in_error(s6_error[13:0]),
        .out_square(s6_square)
    );
    DET_DISTANCE u_distance0 (
        .in_error(s6_error),
        .in_distance(s6_distance1),
        .out_distance(s6_leaf)
    );
    assign s6_search = (kind[6] == PAIR) | (kind[6] == LAYER2) | (kind[6] == LAYER1);

    // The square comes last, so everything else is subtracted before and each decision is one comparison with the square:
    //     distance1 + square < leaf               the answer is better than the best one
    //     node < distance1 + square + margin      the node is worth a lap after this answer
    // A node must also be below the old limit. If the answer is not better, this is the stricter one of the two.
    assign s6_leaf_gap = {1'b0, leaf[6]} - {1'b0, s6_distance1};
    assign s6_better = s6_go & (first[6] | (~s6_error[14] & ($signed({1'b0, s6_square}) < s6_leaf_gap)));

    assign s6_node[1] = s6_next_distance[1];
    assign s6_node[2] = s6_next_distance[2];
    assign s6_node[3] = open3[6];
    generate
        for(i = 1; i <= 3; i = i + 1) begin : NODE
            assign s6_node_gap[i] = {2'b00, s6_node[i]} - {2'b00, s6_margin} - {2'b00, s6_distance1};
            assign s6_below[i] = (s6_node[i] < limit[6]) & (~s6_go | s6_error[14] | ($signed({2'b00, s6_square}) > s6_node_gap[i]));
        end
    endgenerate

    // Only the two nearest symbols of layer 1 are tried
    assign s6_more[1] = s6_go & (kind[6] != LAYER1) & (first[6] | (s6_distance1 < limit[6])) & s6_below[1];
    assign s6_more[2] = s6_go & s6_below[2];
    assign s6_more[3] = s6_below[3];
    assign s6_finish = (laps[6] == LAST_LAP) | ~(s6_more[1] | s6_more[2] | s6_more[3]);
    assign s6_leave = (slot[6] == out_slot) & ((kind[6] == DONE) | (s6_search & s6_finish));

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            kind[1] <= EMPTY;
            leave <= 1'b0;
        end
        else begin
            leave <= s6_leave;
            if(s6_leave) kind[1] <= EMPTY;
            else if(kind[6] == LOAD) kind[1] <= PAIR;
            else if(!s6_search) kind[1] <= kind[6];
            else if(s6_finish) kind[1] <= DONE;
            else if(s6_more[1]) kind[1] <= LAYER1;
            else if(s6_more[2]) kind[1] <= LAYER2;
            else kind[1] <= PAIR;
        end
    end

    always @(posedge clk) begin
        first[1] <= (kind[6] == LOAD);
        laps[1] <= laps[6] + {6'd0, s6_search};
        first3[1] <= first3[6];
        down3[1] <= down3[6];
        position3[1] <= position3[6];
        skip_b[1] <= skip_b[6];
        open3[1] <= open3[6];
        first2[1] <= first2[6];
        down2[1] <= down2[6];
        position2[1] <= position2[6];
        best_x[1] <= (s6_better)? s6_x : best_x[6];
        other[1] <= other[6] | {112{first[6]}};
        s1_x3 <= s6_x[15:12];
        pair_a <= list_symbol(first3[6], down3[6], position3[6]);
        pair_b <= list_symbol(first3[6], down3[6], position3[6] + 4'd1);
        s1_better <= s6_better;
        s1_new_leaf <= s6_leaf;
        s1_old_leaf <= leaf[6];
        s1_margin <= s6_margin;
        s1_next_distance1 <= s6_next_distance[1];
        s1_next_distance2 <= s6_next_distance[2];
    end

    //=============================================================
    //                   Distances for the LLRs
    //=============================================================
    // For a bit that differs between the new answer and the best one, the farther answer of the two has the opposite
    // value. The next lap does not depend on this, so it is done one cycle later.
    assign other_distance = (s1_better)? s1_old_leaf : s1_new_leaf;

    always @(posedge clk) begin
        other_update <= s6_go & ~first[6];
        other_differ <= s6_differ;
    end

    generate
        for(i = 0; i < 4; i = i + 1) begin : OTHER
            wire [3:0] change;

            // The bits of a symbol are its Gray code k ^ (k >> 1)
            assign change = s6_x[4*i +: 4] ^ best_x[6][4*i +: 4];
            assign s6_differ[4*i +: 4] = change ^ {1'b0, change[3:1]};
        end

        for(i = 0; i < 16; i = i + 1) begin : BIT
            wire [6:0] distance;
            wire differ;

            // Bit 0 of a symbol is the MSB
            assign distance = other[1][7*i +: 7];
            assign differ = other_differ[4*(i/4) + 3 - i%4];
            assign next_other[7*i +: 7] = (other_update && differ && (other_distance < distance))? other_distance : distance;

            always @(posedge clk) begin
                if(leave) out_other[7*i +: 7] <= final_distance(next_other[7*i +: 7]);
            end
        end
    endgenerate

    //=============================================================
    //                           Output
    //=============================================================
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) out_valid <= 1'b0;
        else out_valid <= leave;
    end

    always @(posedge clk) begin
        if(leave) begin
            out_k <= slot_k[slot[1]];
            out_x <= best_x[1];
            out_ped <= final_distance((s1_better)? s1_new_leaf : s1_old_leaf);
        end
    end

endmodule

// r times the symbols at 0, 22.5, 45 and 67.5 degrees. The other 12 symbols are turns of 90 degrees, see DET_TERM.
// Every word stands for the middle of its LSB (w + 1/2), in the whole detector. So -x is ~x, and cutting makes no bias.
module DET_PRODUCT (
    input clk,
    input signed [8:0] in_re, // S2.6
    input signed [8:0] in_im,

    output reg [47:0] out_re, // S3.8, symbol t in [12*t +: 12]
    output reg [47:0] out_im
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // cos and sin in U0.7: 118 = 22.5 degrees, 91 = 45 degrees, 49 = 67.5 degrees
    localparam signed [7:0] COS_1 = 8'sd118;
    localparam signed [7:0] COS_2 = 8'sd91;
    localparam signed [7:0] COS_3 = 8'sd49;

    wire signed [13:0] re, im; // S3.10, the 1 at the end is the half LSB
    wire signed [21:0] product_re [1:3]; // S4.17
    wire signed [21:0] product_im [1:3];

    //=============================================================
    //                          Products
    //=============================================================
    assign re = {in_re[8], in_re, 4'b0001};
    assign im = {in_im[8], in_im, 4'b0001};

    assign product_re[1] = re * COS_1 - im * COS_3;
    assign product_im[1] = re * COS_3 + im * COS_1;
    assign product_re[2] = re * COS_2 - im * COS_2;
    assign product_im[2] = re * COS_2 + im * COS_2;
    assign product_re[3] = re * COS_3 - im * COS_1;
    assign product_im[3] = re * COS_1 + im * COS_3;

    always @(posedge clk) begin
        out_re <= {product_re[3][20:9], product_re[2][20:9], product_re[1][20:9], in_re[8], in_re, 2'b00};
        out_im <= {product_im[3][20:9], product_im[2][20:9], product_im[1][20:9], in_im[8], in_im, 2'b00};
    end

endmodule

// Diagonal entry times cos of 0, 22.5, 45 and 67.5 degrees. The diagonal of R is real and never negative.
module DET_SCALE (
    input clk,
    input [7:0] in_r, // U2.6

    output reg [35:0] out_r // U2.7, angle t in [9*t +: 9]
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    localparam [6:0] COS_1 = 7'd118;
    localparam [6:0] COS_2 = 7'd91;
    localparam [6:0] COS_3 = 7'd49;

    wire [18:0] r; // U9.10, the 1 at the end is the half LSB
    wire [18:0] product [1:3];

    //=============================================================
    //                          Products
    //=============================================================
    assign r = {7'd0, in_r, 4'b0001};
    assign product[1] = r * COS_1 + 19'd256;
    assign product[2] = r * COS_2 + 19'd256;
    assign product[3] = r * COS_3 + 19'd256;

    always @(posedge clk) begin
        out_r <= {product[3][18:10], product[2][18:10], product[1][18:10], in_r, 1'b0};
    end

endmodule

// -r x for symbol k: pick the product in the first quadrant, then turn it by 90 degrees x k[3:2] + 180 degrees
module DET_TERM (
    input [47:0] in_re,
    input [47:0] in_im,
    input [3:0] in_k,

    output reg [11:0] out_re,
    output reg [11:0] out_im
);

    wire [11:0] re, im;

    assign re = in_re[12*in_k[1:0] +: 12];
    assign im = in_im[12*in_k[1:0] +: 12];

    always @(*) begin
        case(in_k[3:2])
            2'd0: begin
                out_re = ~re;
                out_im = ~im;
            end
            2'd1: begin
                out_re = im;
                out_im = ~re;
            end
            2'd2: begin
                out_re = re;
                out_im = im;
            end
            default: begin
                out_re = ~im;
                out_im = re;
            end
        endcase
    end

endmodule

// Absolute values of the two coordinates of z
module DET_SIZE (
    input [11:0] in_re, // S3.8
    input [11:0] in_im,

    output [23:0] out_size // {sign of im, sign of re, size of im, size of re}
);

    assign out_size[10:0] = in_re[10:0] ^ {11{in_re[11]}};
    assign out_size[21:11] = in_im[10:0] ^ {11{in_im[11]}};
    assign out_size[23:22] = {in_im[11], in_re[11]};

endmodule

// Folds z into the sector from 0 to 45 degrees, where only 3 of the 16 symbols are left to choose from
module DET_SORT (
    input [23:0] in_size, // from DET_SIZE

    output [24:0] out_fold // {swap, sign of im, sign of re, smaller, larger}
);

    wire swap;

    assign swap = (in_size[21:11] > in_size[10:0]);
    assign out_fold = {swap, in_size[23:22], (swap)? in_size[10:0] : in_size[21:11], (swap)? in_size[21:11] : in_size[10:0]};

endmodule

// Nearest symbol of a folded z. The sector from 0 to 45 degrees is cut at 11.25, 22.5 and 33.75 degrees, and the slope
// of these lines is close to 1/5, 1/2 and 2/3.
module DET_SECTOR #(
    parameter FINE = 0 // 1: slope 1/5, 0: slope 1/4, which needs no adder
) (
    input [24:0] in_fold,

    output reg [1:0] out_part, // 0: 0 to 11.25 degrees, 3: 33.75 to 45 degrees
    output [3:0] out_k,
    output out_down // the second nearest symbol is 1: k - 1, 0: k + 1
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    wire [10:0] larger, smaller;
    wire [13:0] smaller_x5;
    wire [12:0] smaller_x3;
    wire near_axis;
    wire [1:0] quadrant;
    wire [2:0] part;
    wire [4:0] index; // in steps of 11.25 degrees

    //=============================================================
    //                         Angle Tests
    //=============================================================
    assign larger = in_fold[10:0];
    assign smaller = in_fold[21:11];
    assign smaller_x5 = {1'b0, smaller, 2'b00} + {3'd0, smaller} + 14'd2;
    assign smaller_x3 = {1'b0, smaller, 1'b0} + {2'd0, smaller};
    assign near_axis = (FINE)? (smaller_x5[13:2] < {3'd0, larger[10:2]}) : (smaller < {2'd0, larger[10:2]});

    always @(*) begin
        out_part = 2'd2;
        if(smaller_x3[12:1] >= {1'b0, larger}) out_part = 2'd3;
        else if(near_axis) out_part = 2'd0;
        else if(smaller < {1'b0, larger[10:1]}) out_part = 2'd1;
    end

    //=============================================================
    //                           Unfold
    //=============================================================
    assign quadrant = {in_fold[23], in_fold[23] ^ in_fold[22]};
    assign part = {1'b0, out_part} ^ {3{in_fold[24] ^ quadrant[0]}};
    assign index = {quadrant, part};
    assign out_k = index[4:1] + {3'd0, index[0]};
    assign out_down = index[0];

endmodule

// Nearest and second nearest symbol of a folded z, with the errors z - r x of both. All differences run in parallel with
// the angle tests. For a swapped z the two coordinates of an error are swapped too, which does not change its length.
module DET_NEAREST #(
    parameter FINE = 0
) (
    input [24:0] in_fold,
    input [35:0] in_diag, // from DET_SCALE

    output [3:0] out_k,
    output out_down,
    output reg [14:0] out_error, // {too large, two coordinates in U0.7}
    output reg [14:0] out_second_error
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    wire [1:0] part;
    wire [9:0] larger, smaller; // U3.7
    wire [9:0] difference [0:4];
    wire [7:0] size [0:4]; // {1 or more, U0.7}
    wire [7:0] size_smaller;
    wire [14:0] error [0:2]; // symbols at 0, 22.5 and 45 degrees

    genvar i;

    //=============================================================
    //                         Angle Tests
    //=============================================================
    DET_SECTOR #(.FINE(FINE)) u_sector (
        .in_fold(in_fold),
        .out_part(part),
        .out_k(out_k),
        .out_down(out_down)
    );

    //=============================================================
    //                           Errors
    //=============================================================
    assign larger = in_fold[10:1];
    assign smaller = in_fold[21:12];
    assign difference[0] = larger - {1'b0, in_diag[8:0]};
    assign difference[1] = larger - {1'b0, in_diag[17:9]};
    assign difference[2] = larger - {1'b0, in_diag[26:18]};
    assign difference[3] = smaller - {1'b0, in_diag[35:27]};
    assign difference[4] = smaller - {1'b0, in_diag[26:18]};

    generate
        for(i = 0; i < 5; i = i + 1) begin : SIZE
            assign size[i][6:0] = difference[i][6:0] ^ {7{difference[i][9]}};
            assign size[i][7] = (difference[i][8] ^ difference[i][9]) | (difference[i][7] ^ difference[i][9]);
        end
    endgenerate

    // The symbol at 0 degrees has no imaginary part
    assign size_smaller[6:0] = smaller[6:0] ^ {7{smaller[9]}};
    assign size_smaller[7] = (smaller[8] ^ smaller[9]) | (smaller[7] ^ smaller[9]);

    assign error[0] = {size[0][7] | size_smaller[7], size[0][6:0], size_smaller[6:0]};
    assign error[1] = {size[1][7] | size[3][7], size[1][6:0], size[3][6:0]};
    assign error[2] = {size[2][7] | size[4][7], size[2][6:0], size[4][6:0]};

    always @(*) begin
        case(part)
            2'd0: begin
                out_error = error[0];
                out_second_error = error[1];
            end
            2'd1: begin
                out_error = error[1];
                out_second_error = error[0];
            end
            2'd2: begin
                out_error = error[1];
                out_second_error = error[2];
            end
            default: begin
                out_error = error[2];
                out_second_error = error[1];
            end
        endcase
    end

endmodule

// Error z - r x for any symbol k
module DET_ERROR (
    input [11:0] in_re, // S3.8
    input [11:0] in_im,
    input [35:0] in_diag, // from DET_SCALE
    input [3:0] in_k,

    output [14:0] out_error // {too large, re and im in U0.7}
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    wire [9:0] z [0:1]; // S2.7, 0: re, 1: im
    wire [3:0] angle [0:1];
    wire [8:0] scale [0:1];
    wire [9:0] difference [0:1];
    wire [7:0] size [0:1];

    genvar i;

    //=============================================================
    //                         Differences
    //=============================================================
    assign z[0] = in_re[10:1];
    assign z[1] = in_im[10:1];
    assign angle[0] = in_k;
    assign angle[1] = in_k - 4'd4; // sin(a) = cos(a - 90 degrees)

    generate
        for(i = 0; i < 2; i = i + 1) begin : COORDINATE
            wire [1:0] entry;
            wire negative;

            // cos falls from 0 to 90 degrees and comes back from 90 to 180: entries 0, 1, 2, 3, none, 3, 2, 1, 0
            assign entry = (angle[i][2])? 2'd0 - angle[i][1:0] : angle[i][1:0];
            assign negative = angle[i][3] ^ angle[i][2];
            assign scale[i] = (angle[i][2:0] == 3'd4)? 9'd0 : in_diag[9*entry +: 9];
            assign difference[i] = (negative)? z[i] + {1'b0, scale[i]} : z[i] - {1'b0, scale[i]};
            assign size[i][6:0] = difference[i][6:0] ^ {7{difference[i][9]}};
            assign size[i][7] = (difference[i][8] ^ difference[i][9]) | (difference[i][7] ^ difference[i][9]);
        end
    endgenerate

    assign out_error = {size[0][7] | size[1][7], size[0][6:0], size[1][6:0]};

endmodule

// |error|^2, cut to the LSB of a distance
module DET_SQUARE (
    input [13:0] in_error, // two coordinates in U0.7

    output [6:0] out_square // U1.6
);

    wire [6:0] a, b;
    wire [14:0] square; // U1.14

    // (a + 1/2)^2 = a (a + 1) + 1/4
    assign a = in_error[13:7];
    assign b = in_error[6:0];
    assign square = a * ({8'd0, a} + 15'd1) + b * ({8'd0, b} + 15'd1);
    assign out_square = square[14:8];

endmodule

// Adds |error|^2 to a distance. The largest value 127 also stands for "no node".
module DET_DISTANCE (
    input [14:0] in_error, // {too large, two coordinates in U0.7}
    input [6:0] in_distance, // U1.6

    output [6:0] out_distance
);

    wire [6:0] square;
    wire [7:0] sum;

    DET_SQUARE u_square (
        .in_error(in_error[13:0]),
        .out_square(square)
    );
    assign sum = {1'b0, square} + {1'b0, in_distance};
    assign out_distance = sum[6:0] | {7{sum[7] | in_error[14]}};

endmodule
