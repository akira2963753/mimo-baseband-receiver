/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    PATTERN.sv
* Project:      MIMO Baseband Receiver
* Module:       PATTERN
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

module PATTERN (
    output logic clk,
    output logic rst_n,
    output logic in_valid,
    output logic [6:0] in_k,
    output logic [39:0] in_y_re, // S3.6, layer i at [10*i +: 10]
    output logic [39:0] in_y_im,
    output logic [35:0] in_r_diag, // S2.6, layer i at [9*i +: 9]
    output logic [53:0] in_r_re, // S2.6, r01, r02, r03, r12, r13, r23 at [9*i +: 9]
    output logic [53:0] in_r_im,
    output logic [6:0] in_margin, // U1.6

    input in_ready,
    input out_valid,
    input [6:0] out_k,
    input [15:0] out_x, // symbol of layer i at [4*i +: 4]
    input [6:0] out_ped, // U1.6
    input [111:0] out_other // U1.6, bit b of layer i (b = 0: MSB) at [7*(4*i + b) +: 7]
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 0.624;  // 1.6 GHz
    localparam TIMEOUT = 10000000;
    localparam SYMBOL_SIZE = 122; // subcarriers of one OFDM symbol in this lane
    localparam MAX_LAPS = 128;
    localparam [6:0] MARGIN = 7'd13; // 2 sigma^2 = 0.2 at 16 dB, the SNR of the input file
    localparam real PI = 3.14159265358979323846;
    localparam real INFINITE = 1.0e9; // distance of a node that does not exist
    localparam real DISTANCE_MAX = 127 / 64.0; // largest value of U1.6
    localparam real CYCLE_MAX = 52.0; // cycles per vector: 122 vectors in 4 us, SPEC 4.4 rule 4

    // Distances in LSB of U1.6. OVER: share of the values that may be further away than MAX.
    localparam real X_ERROR_MAX = 2.0; // rule 7
    localparam real X_ERROR_OVER = 0.005;
    localparam real X_ERROR_MEAN = 1 / 16.0;
    localparam real PED_ERROR_MAX = 4.0; // rule 8
    localparam real PED_ERROR_OVER = 0.005;
    localparam real PED_ERROR_MEAN = 1.0;
    localparam real OTHER_ERROR_MAX = 4.0; // rule 9
    localparam real OTHER_ERROR_OVER = 0.06;

    int fd;
    int cycle_cnt;

    bit [223:0] VECTOR [$]; // {in_y_re, in_y_im, in_r_diag, in_r_re, in_r_im}

    real y_re [0:3], y_im [0:3]; // [layer], the vector that is checked
    real r_re [0:3][0:3], r_im [0:3][0:3]; // [row][column]
    int gold_x [0:3]; // best answer of this vector
    real gold_ped;
    real gold_other [0:3][0:3]; // [layer][bit]
    real x_error_sum, ped_error_sum;
    int x_over_cnt, ped_over_cnt, other_over_cnt;

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    always @(posedge clk) cycle_cnt++;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_k = '0;
        in_y_re = '0;
        in_y_im = '0;
        in_r_diag = '0;
        in_r_re = '0;
        in_r_im = '0;
        in_margin = MARGIN;

        rst_n = 1'b1;
        force clk = 1'b0;
        #20 rst_n = 1'b0;
        #20 rst_n = 1'b1;
        release clk;
        @(negedge clk);
    endtask

    //=============================================================
    //                     Input Loading Task
    //=============================================================

    task load_input_file();
        bit [223:0] word;

        fd = $fopen("../00_TESTBED/src/yr.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("             [ERROR] Cannot open input file yr.hex           ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) VECTOR.push_back(word);

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d vectors]    ", VECTOR.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_k = 'x;
        in_y_re = 'x;
        in_y_im = 'x;
        in_r_diag = 'x;
        in_r_re = 'x;
        in_r_im = 'x;
    endtask

    // The first half comes as fast as in_ready allows, to measure the speed. The second half has random idle cycles.
    task automatic driver();
        int gap_max;

        for(int n = 0; n < VECTOR.size(); n++) begin
            if(n % SYMBOL_SIZE == 0) gap_max = (n < VECTOR.size() / 2)? 0 : 20 * $urandom_range(0, 4);

            in_valid = 1'b1;
            in_k = n % SYMBOL_SIZE;
            {in_y_re, in_y_im, in_r_diag, in_r_re, in_r_im} = VECTOR[n];
            while(in_ready !== 1'b1) @(negedge clk);
            @(negedge clk);
            drive_idle();
            repeat($urandom_range(0, gap_max)) @(negedge clk);
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    task automatic fail(input string rule, input int n, input real value, allowed);
        $display("=============================================================");
        $display("    [ERROR] %s", rule);
        $display("    [ERROR] After vector %0d (k = %0d): Got %.4f, the limit is %.4f", n, n % SYMBOL_SIZE, value, allowed);
        $display("=============================================================");
        $fatal();
    endtask

    function automatic real limit(input real value, value_max);
        limit = (value > value_max)? value_max : value;
    endfunction

    // The answer may differ from the golden one if it is about as good. So the distances are compared, not the symbols.
    task automatic check_vector(input int n);
        int x [0:3];
        real ped, error;

        det_gold(n);
        for(int i = 0; i < 4; i++) x[i] = out_x[4*i +: 4];
        ped = answer_distance(x);

        // (1) out_x: how much further away than the golden answer
        error = (limit(ped, 2.0) - limit(gold_ped, 2.0)) * 64;
        if(error < 0) error = 0;
        x_error_sum += error;
        if(error > X_ERROR_MAX) x_over_cnt++;

        // (2) out_ped: against the real distance of out_x
        error = absolute(out_ped - limit(ped, DISTANCE_MAX) * 64);
        ped_error_sum += error;
        if(error > PED_ERROR_MAX) ped_over_cnt++;

        // (3) out_other
        for(int i = 0; i < 4; i++) begin
            for(int b = 0; b < 4; b++) begin
                error = absolute(out_other[7*(4*i + b) +: 7] - limit(gold_other[i][b], DISTANCE_MAX) * 64);
                if(error > OTHER_ERROR_MAX) other_over_cnt++;
            end
        end
    endtask

    task automatic check();
        int out_cnt, vector_num, start_cycle;
        real cycle_mean, x_error_mean, ped_error_mean;
        real x_over, ped_over, other_over; // shares of the values above the limit

        vector_num = VECTOR.size();
        start_cycle = cycle_cnt;

        while(out_cnt < vector_num) begin
            @(negedge clk);
            if(out_valid === 1'b1) begin
                // Expected k from the count, because out_k may be wrong itself
                if(out_k !== out_cnt % SYMBOL_SIZE) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d: Exp k %0d, Got k %0d", out_cnt, out_cnt % SYMBOL_SIZE, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                // An unknown bit would turn into 0 in the conversion to int and real
                if($isunknown({out_x, out_ped, out_other})) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d, k = %0d: output is unknown", out_cnt, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                check_vector(out_cnt);

                // Stop as soon as the whole test cannot pass any more
                x_over = real'(x_over_cnt) / vector_num;
                ped_over = real'(ped_over_cnt) / vector_num;
                other_over = real'(other_over_cnt) / (vector_num * 16);
                if(x_over > X_ERROR_OVER) fail("Rule 7: share of out_x above 2 LSB", out_cnt, x_over, X_ERROR_OVER);
                if(ped_over > PED_ERROR_OVER) fail("Rule 8: share of out_ped above 4 LSB", out_cnt, ped_over, PED_ERROR_OVER);
                if(other_over > OTHER_ERROR_OVER) fail("Rule 9: share of out_other above 4 LSB", out_cnt, other_over, OTHER_ERROR_OVER);

                out_cnt++;
                if(out_cnt == vector_num / 2) cycle_mean = real'(cycle_cnt - start_cycle) / out_cnt;
            end
        end

        x_error_mean = x_error_sum / vector_num;
        ped_error_mean = ped_error_sum / vector_num;
        if(cycle_mean > CYCLE_MAX) fail("Rule 4: cycles per vector", vector_num / 2 - 1, cycle_mean, CYCLE_MAX);
        if(x_error_mean > X_ERROR_MEAN) fail("Rule 7: mean error of out_x", vector_num - 1, x_error_mean, X_ERROR_MEAN);
        if(ped_error_mean > PED_ERROR_MEAN) fail("Rule 8: mean error of out_ped", vector_num - 1, ped_error_mean, PED_ERROR_MEAN);

        $display("=============================================================");
        $display("               [SUCCESS] All %0d VECTORS PASS                ", vector_num);
        $display("        out_x:     mean %.4f LSB, %.3f %% above 2 LSB        ", x_error_mean, 100 * x_over);
        $display("        out_ped:   mean %.4f LSB, %.3f %% above 4 LSB        ", ped_error_mean, 100 * ped_over);
        $display("        out_other: %.3f %% above 4 LSB                       ", 100 * other_over);
        $display("        Speed:     %.2f cycles per vector                    ", cycle_mean);
        $display("=============================================================");
    endtask

    //=============================================================
    //                       Timing Watchdog
    //=============================================================

    initial begin
        #(TIMEOUT);
        $display("=============================================================");
        $display("     [TIMEOUT] Simulation time exceeded watchdog limit       ");
        $display("=============================================================");
        $fatal();
    end

    //=============================================================
    //                          Main Flow
    //=============================================================

    initial begin
        drive_reset();
        load_input_file();
        fork
            driver();
            check();
        join
        #100;
        $finish;
    end

    //=============================================================
    //                    Golden Model Function
    //=============================================================

    function automatic real absolute(input real value);
        absolute = (value < 0)? -value : value;
    endfunction

    // Distance that layer adds when z is left after the layers above it and symbol k is chosen: |z - r x|^2
    function automatic real step_distance(input real z_re, z_im, input int layer, k);
        real error_re, error_im;

        error_re = z_re - r_re[layer][layer] * $cos(k * PI / 8);
        error_im = z_im - r_re[layer][layer] * $sin(k * PI / 8);
        step_distance = error_re * error_re + error_im * error_im;
    endfunction

    // z of layer: y minus r x of the layers above it
    function automatic void subtract(input int layer, input int x [0:3], output real z_re, z_im);
        z_re = y_re[layer];
        z_im = y_im[layer];
        for(int j = layer + 1; j < 4; j++) begin
            z_re -= r_re[layer][j] * $cos(x[j] * PI / 8) - r_im[layer][j] * $sin(x[j] * PI / 8);
            z_im -= r_re[layer][j] * $sin(x[j] * PI / 8) + r_im[layer][j] * $cos(x[j] * PI / 8);
        end
    endfunction

    // Distance of a complete answer, the formula in SPEC 4.1
    function automatic real answer_distance(input int x [0:3]);
        real z_re, z_im;

        answer_distance = 0;
        for(int i = 0; i < 4; i++) begin
            subtract(i, x, z_re, z_im);
            answer_distance += step_distance(z_re, z_im, i, x[i]);
        end
    endfunction

    // Nearest symbol of z, and on which side the second nearest one lies (1 or -1)
    function automatic void nearest(input real z_re, z_im, output int k, side);
        real angle; // in steps of 22.5 degrees

        angle = $atan2(z_im, z_re) * 8 / PI;
        k = $rtoi($floor(angle + 0.5));
        side = (angle >= k)? 1 : -1;
        k = (k + 16) % 16;
    endfunction

    // Symbol at a position of a list: the nearest one, then by turns on both sides of it, further and further away
    function automatic int list_symbol(input int first, side, position);
        int offset;

        offset = (position % 2 == 1)? (position + 1) / 2 : -position / 2;
        list_symbol = (first + side * offset + 16) % 16;
    endfunction

    // Best-First search with real numbers, the same laps as 01_sw/models/bestfirst.py. Fills gold_x, gold_ped, gold_other.
    function automatic void det_gold(input int n);
        bit [39:0] word_y_re, word_y_im;
        bit [35:0] word_diag;
        bit [53:0] word_r_re, word_r_im;
        int x [0:3], pair_x [0:3];
        int entry, laps, start, chosen, next_symbol, unused;
        int first [1:3], side [1:3], position [1:3]; // list of a layer on the last path
        int lane_first [0:1], lane_side [0:1];
        real z_re [0:2], z_im [0:2], lane_re [0:1], lane_im [0:1];
        real lane_base [0:1], lane_sum [0:1];
        real base, distance2, distance1, distance0, waiting, after, open, further, next_distance;
        bit used_b, go, differ, more1, more2, more3;

        // (1) Words to real numbers
        {word_y_re, word_y_im, word_diag, word_r_re, word_r_im} = VECTOR[n];
        entry = 0;
        for(int i = 0; i < 4; i++) begin
            y_re[i] = $signed(word_y_re[10*i +: 10]) / 64.0; // S3.6
            y_im[i] = $signed(word_y_im[10*i +: 10]) / 64.0;
            r_re[i][i] = $signed(word_diag[9*i +: 9]) / 64.0; // S2.6
            r_im[i][i] = 0;
            for(int j = i + 1; j < 4; j++) begin
                r_re[i][j] = $signed(word_r_re[9*entry +: 9]) / 64.0;
                r_im[i][j] = $signed(word_r_im[9*entry +: 9]) / 64.0;
                entry++;
            end
            for(int b = 0; b < 4; b++) gold_other[i][b] = INFINITE;
        end

        // (2) Search. start: layer where the next lap takes a new symbol
        gold_ped = INFINITE;
        nearest(y_re[3], y_im[3], first[3], side[3]);
        position[3] = 0;
        used_b = 1'b0;
        laps = 0;
        start = 3;
        do begin
            laps++;
            go = 1'b1;

            if(start == 3) begin
                // The next two symbols of layer 3, each with its nearest symbol of layer 2
                for(int lane = 0; lane < 2; lane++) begin
                    pair_x[3] = list_symbol(first[3], side[3], position[3] + lane);
                    lane_base[lane] = step_distance(y_re[3], y_im[3], 3, pair_x[3]);
                    subtract(2, pair_x, lane_re[lane], lane_im[lane]);
                    nearest(lane_re[lane], lane_im[lane], lane_first[lane], lane_side[lane]);
                    lane_sum[lane] = lane_base[lane] + step_distance(lane_re[lane], lane_im[lane], 2, lane_first[lane]);
                    if(position[3] + lane > 15 || (lane == 1 && used_b)) lane_sum[lane] = INFINITE;
                end

                // The nearer one goes on, the other one waits if it is worth a lap
                chosen = (lane_sum[1] < lane_sum[0])? 1 : 0;
                x[3] = list_symbol(first[3], side[3], position[3] + chosen);
                base = lane_base[chosen];
                z_re[2] = lane_re[chosen];
                z_im[2] = lane_im[chosen];
                first[2] = lane_first[chosen];
                side[2] = lane_side[chosen];
                position[2] = 0;
                distance2 = lane_sum[chosen];
                waiting = lane_sum[1 - chosen];
                next_symbol = list_symbol(first[3], side[3], position[3] + 2);
                after = (position[3] < 14)? step_distance(y_re[3], y_im[3], 3, next_symbol) : INFINITE;
                go = (laps == 1) || (distance2 < gold_ped + MARGIN / 64.0);

                if(waiting >= gold_ped + MARGIN / 64.0) begin
                    waiting = INFINITE;
                    position[3] += 2;
                    used_b = 1'b0;
                end
                else if(chosen == 0) begin
                    position[3] += 1;
                    used_b = 1'b0;
                end
                else used_b = 1'b1;
            end
            else if(start == 2) begin
                position[2]++;
                distance2 = base + step_distance(z_re[2], z_im[2], 2, list_symbol(first[2], side[2], position[2]));
            end
            else position[1]++;

            more1 = 1'b0;
            more2 = 1'b0;
            if(go) begin
                // Down to layer 0
                x[2] = list_symbol(first[2], side[2], position[2]);
                if(start != 1) begin
                    subtract(1, x, z_re[1], z_im[1]);
                    nearest(z_re[1], z_im[1], first[1], side[1]);
                    position[1] = 0;
                end
                x[1] = list_symbol(first[1], side[1], position[1]);
                distance1 = distance2 + step_distance(z_re[1], z_im[1], 1, x[1]);
                subtract(0, x, z_re[0], z_im[0]);
                nearest(z_re[0], z_im[0], x[0], unused);
                distance0 = distance1 + step_distance(z_re[0], z_im[0], 0, x[0]);

                // For a bit that differs from the best answer, the further one of the two has the opposite value
                further = (distance0 > gold_ped)? distance0 : gold_ped;
                if(laps > 1) begin
                    for(int i = 0; i < 4; i++) begin
                        for(int b = 0; b < 4; b++) begin
                            differ = gray_bit(x[i], b) != gray_bit(gold_x[i], b);
                            if(differ && further < gold_other[i][b]) gold_other[i][b] = further;
                        end
                    end
                end
                if(distance0 < gold_ped) begin
                    gold_ped = distance0;
                    gold_x = x;
                end

                // Layer 1 has 2 symbols to try, layer 2 has 8
                next_symbol = list_symbol(first[1], side[1], 1);
                next_distance = distance2 + step_distance(z_re[1], z_im[1], 1, next_symbol);
                more1 = (position[1] == 0) && (next_distance < gold_ped + MARGIN / 64.0);
                next_symbol = list_symbol(first[2], side[2], position[2] + 1);
                next_distance = base + step_distance(z_re[2], z_im[2], 2, next_symbol);
                more2 = (position[2] < 7) && (next_distance < gold_ped + MARGIN / 64.0);
            end

            open = (waiting < after)? waiting : after;
            more3 = (open < gold_ped + MARGIN / 64.0);
            start = (more1)? 1 : (more2)? 2 : 3;
        end
        while((more1 || more2 || more3) && laps < MAX_LAPS);
    endfunction

    // Bit b of symbol k, 0 is the MSB. The bits are the Gray code of k.
    function automatic bit gray_bit(input int k, b);
        bit [3:0] code;

        code = k ^ (k >> 1);
        gray_bit = code[3 - b];
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    CONTROL_KNOWN: assert property(
        @(posedge clk) disable iff(!rst_n)
        !$isunknown({in_ready, out_valid})
    )
    else $fatal(1, "[ERROR]: in_ready and out_valid must never be unknown");

    RESET_VALID_LOW: assert property(
        @(posedge clk)
        !rst_n |-> !out_valid
    )
    else $fatal(1, "[ERROR]: out_valid must be 0 during reset");

endmodule
