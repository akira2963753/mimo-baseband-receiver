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
    output logic [1:0] in_col,
    output logic [6:0] in_k,
    output logic [35:0] in_qh_re, // one column of Q^H, 4 x S0.8, row i at [9*i +: 9]
    output logic [35:0] in_qh_im,
    output logic [35:0] in_y_re, // 4 x S3.5, RX antenna i at [9*i +: 9]
    output logic [35:0] in_y_im,

    input out_valid,
    input [6:0] out_k,
    input [39:0] out_y_re, // 4 x S3.6, layer i at [10*i +: 10]
    input [39:0] out_y_im
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 0.624;  // 1.6 GHz
    localparam TIMEOUT = 10000000;
    localparam LATENCY_MAX = 16; // cycles from the last column to the output, SPEC 3.4
    localparam real ERROR_MAX = 1.0; // LSB of S3.6, SPEC 3.4
    localparam real ERROR_MEAN = 0.5;
    int fd;
    int cycle_cnt;

    bit [35:0] Y_RE [$];
    bit [35:0] Y_IM [$];
    bit [143:0] QH_RE [$]; // column c at [36*c +: 36]
    bit [143:0] QH_IM [$];
    int last_cycle [$]; // cycle of column 3 of every vector that was sent

    real gold_re [0:3]; // Q^H y of the vector that is checked
    real gold_im [0:3];
    real error_max, error_sum;

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    always @(posedge clk) cycle_cnt++;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_col = '0;
        in_k = '0;
        in_qh_re = '0;
        in_qh_im = '0;
        in_y_re = '0;
        in_y_im = '0;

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
        bit [359:0] word;

        fd = $fopen("../00_TESTBED/src/yq.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("             [ERROR] Cannot open input file yq.hex           ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) begin
            Y_RE.push_back(word[359:324]);
            Y_IM.push_back(word[323:288]);
            QH_RE.push_back(word[287:144]);
            QH_IM.push_back(word[143:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d vectors]    ", Y_RE.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_col = 'x;
        in_k = 'x;
        in_qh_re = 'x;
        in_qh_im = 'x;
        in_y_re = 'x;
        in_y_im = 'x;
    endtask

    // Columns are at least 4 cycles apart. Some symbols have no gap at all, the others 0 to gap_max more idle cycles.
    task automatic driver();
        int gap_max;

        for(int n = 0; n < Y_RE.size(); n++) begin
            if(n % 122 == 0) gap_max = 4 * $urandom_range(0, 2);

            for(int c = 0; c < 4; c++) begin
                in_valid = 1'b1;
                in_col = c;
                in_k = n % 122;
                in_qh_re = QH_RE[n][36*c +: 36];
                in_qh_im = QH_IM[n][36*c +: 36];
                in_y_re = Y_RE[n];
                in_y_im = Y_IM[n];
                if(c == 3) last_cycle.push_back(cycle_cnt);
                @(negedge clk);
                drive_idle();
                repeat(3 + $urandom_range(0, gap_max)) @(negedge clk);
            end
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    task automatic check_value(input string part, input int n, i, input logic [9:0] dut, input real gold);
        real error;

        error = $signed(dut) - gold * 64; // in LSB of S3.6
        if(error < 0) error = -error;
        if(error > ERROR_MAX) begin
            $display("=============================================================");
            $display("    [ERROR] vector %0d, k = %0d, %s [%0d]: Exp %f, Got %f", n, n % 122, part, i, gold, $signed(dut) / 64.0);
            $display("=============================================================");
            $fatal();
        end
        if(error > error_max) error_max = error;
        error_sum += error;
    endtask

    task automatic check();
        int out_cnt, vector_num, latency;
        real error_mean;

        vector_num = Y_RE.size();

        while(out_cnt < vector_num) begin
            @(negedge clk);
            if(out_valid === 1'b1) begin
                // Expected k from the count, because out_k may be wrong itself
                if(out_k !== out_cnt % 122) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d: Exp k %0d, Got k %0d", out_cnt, out_cnt % 122, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                // An unknown bit would turn into 0 in the conversion to real
                if($isunknown({out_y_re, out_y_im})) begin
                    $display("=============================================================");
                    $display("    [ERROR] vector %0d, k = %0d: output is unknown", out_cnt, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                if(last_cycle.size() == 0) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d comes before its last column", out_cnt);
                    $display("=============================================================");
                    $fatal();
                end

                latency = cycle_cnt - last_cycle.pop_front();
                if(latency > LATENCY_MAX) begin
                    $display("=============================================================");
                    $display("    [ERROR] vector %0d: latency is %0d cycles, the limit is %0d", out_cnt, latency, LATENCY_MAX);
                    $display("=============================================================");
                    $fatal();
                end

                qhy_gold(out_cnt);
                for(int i = 0; i < 4; i++) begin
                    check_value("re", out_cnt, i, out_y_re[10*i +: 10], gold_re[i]);
                    check_value("im", out_cnt, i, out_y_im[10*i +: 10], gold_im[i]);
                end
                out_cnt++;
            end
        end

        error_mean = error_sum / (vector_num * 8);
        if(error_mean > ERROR_MEAN) begin
            $display("=============================================================");
            $display("    [ERROR] Mean error is %.3f LSB, the limit is %.3f LSB", error_mean, ERROR_MEAN);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("               [SUCCESS] All %0d VECTORS PASS                ", vector_num);
        $display("        Error:   max %.3f LSB, mean %.3f LSB                 ", error_max, error_mean);
        $display("        Latency: %0d cycles after the last column            ", latency);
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

    // Range of the output format S3.6
    function automatic real limit(input real value);
        if(value > 511 / 64.0) return 511 / 64.0;
        else if(value < -8.0) return -8.0;
        else return value;
    endfunction

    // Fills gold_re and gold_im with Q^H y of vector n
    function automatic void qhy_gold(input int n);
        real a, b, c, d; // (a + jb) of Q^H times (c + jd) of y

        for(int i = 0; i < 4; i++) begin
            gold_re[i] = 0;
            gold_im[i] = 0;
            for(int j = 0; j < 4; j++) begin
                a = $signed(QH_RE[n][36*j + 9*i +: 9]) / 256.0; // S0.8
                b = $signed(QH_IM[n][36*j + 9*i +: 9]) / 256.0;
                c = $signed(Y_RE[n][9*j +: 9]) / 32.0; // S3.5
                d = $signed(Y_IM[n][9*j +: 9]) / 32.0;
                gold_re[i] += a * c - b * d;
                gold_im[i] += a * d + b * c;
            end
            gold_re[i] = limit(gold_re[i]);
            gold_im[i] = limit(gold_im[i]);
        end
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_k, out_y_re, out_y_im} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
