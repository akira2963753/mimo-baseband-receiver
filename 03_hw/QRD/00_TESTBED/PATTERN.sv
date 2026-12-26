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
    output logic [7:0] in_k,
    output logic [35:0] in_h_re, // one column of H, 4 x S2.6, row i at [9*i +: 9]
    output logic [35:0] in_h_im,

    input out_valid,
    input [7:0] out_k,
    input [2:0] out_col,
    input [35:0] out_re, // one column, row i at [9*i +: 9], R in S2.6 (columns 0 to 3), Q^H in S0.8 (columns 4 to 7)
    input [35:0] out_im
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 1.248;  // 800 MHz
    localparam TIMEOUT = 10000000;
    localparam real R_ERROR_MAX = 1.0; // LSB of S2.6, SPEC 3.4
    localparam real R_ERROR_MEAN = 0.5;
    localparam real QHH_ERROR_MAX = 1.0; // Q^H x H against R, also in LSB of S2.6
    localparam real QHH_ERROR_MEAN = 0.25;
    int fd;

    bit [35:0] H_RE [$]; // column c of matrix m at [4*m + c]
    bit [35:0] H_IM [$];

    real h_re [0:3][0:3]; // [row][column], the matrix that is checked
    real h_im [0:3][0:3];
    real gold_re [0:3][0:3]; // R of this matrix
    real gold_im [0:3][0:3];
    real dut_re [0:3][0:7]; // [R | Q^H] of the DUT
    real dut_im [0:3][0:7];
    real r_error_max, r_error_sum, qhh_error_max, qhh_error_sum;

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_k = '0;
        in_h_re = '0;
        in_h_im = '0;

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
        bit [71:0] word;

        fd = $fopen("../00_TESTBED/src/h.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("             [ERROR] Cannot open input file h.hex            ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) begin
            H_RE.push_back(word[71:36]);
            H_IM.push_back(word[35:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d matrices]   ", H_RE.size() / 4);
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_k = 'x;
        in_h_re = 'x;
        in_h_im = 'x;
    endtask

    // The 4 columns are 2 cycles apart. QRD then needs 8 more cycles for the identity, so matrices are 16 cycles apart.
    task automatic driver();
        int gap_max;

        for(int m = 0; m < H_RE.size() / 4; m++) begin
            // Some frames without any gap, the others with 0 to gap_max idle cycles between two matrices
            if(m % 255 == 0) gap_max = 5 * $urandom_range(0, 3);

            for(int c = 0; c < 4; c++) begin
                in_valid = 1'b1;
                in_k = m % 255;
                in_h_re = H_RE[4*m + c];
                in_h_im = H_IM[4*m + c];
                @(negedge clk);
                drive_idle();
                @(negedge clk);
            end

            repeat(8 + $urandom_range(0, gap_max)) @(negedge clk);
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    // Error of one real value in LSB of S2.6
    function automatic real error_of(input real dut, gold);
        error_of = (dut - gold) * 64;
        if(error_of < 0) error_of = -error_of;
    endfunction

    task automatic fail(
        input string part,
        input int m, i, j,
        input real dut, gold
    );
        $display("=============================================================");
        $display("    [ERROR] matrix %0d, k = %0d, %s [%0d][%0d]: Exp %f, Got %f", m, m % 255, part, i, j, gold, dut);
        $display("=============================================================");
        $fatal();
    endtask

    // R against the golden R, limited to the range of S2.6
    task automatic check_r(input string part, input int m, i, j, input real dut, gold);
        real error;

        error = error_of(dut, limit(gold));
        if(error > R_ERROR_MAX) fail(part, m, i, j, dut, limit(gold));
        if(error > r_error_max) r_error_max = error;
        r_error_sum += error;
    endtask

    // Q^H x H against the golden R, without a limit
    task automatic check_qhh(input string part, input int m, i, j, input real dut, gold);
        real error;

        error = error_of(dut, gold);
        if(error > QHH_ERROR_MAX) fail(part, m, i, j, dut, gold);
        if(error > qhh_error_max) qhh_error_max = error;
        qhh_error_sum += error;
    endtask

    // Q^H itself is not compared: if H is almost singular, a tiny error inside turns a row of Q^H a lot, without any harm.
    // Q^H x H has to give R anyway.
    task automatic check_matrix(input int m);
        real re, im;

        qrd_gold(m);

        for(int i = 0; i < 4; i++) begin
            for(int j = 0; j < 4; j++) begin
                // (1) R: the lower left part is exactly 0, the diagonal is real and not negative
                if(j < i && dut_re[i][j] != 0) fail("R re", m, i, j, dut_re[i][j], 0);
                if(j <= i && dut_im[i][j] != 0) fail("R im", m, i, j, dut_im[i][j], 0);
                if(j == i && dut_re[i][j] < 0) fail("R re", m, i, j, dut_re[i][j], gold_re[i][j]);
                if(j >= i) check_r("R re", m, i, j, dut_re[i][j], gold_re[i][j]);
                if(j > i) check_r("R im", m, i, j, dut_im[i][j], gold_im[i][j]);

                // (2) Q^H x H
                re = 0;
                im = 0;
                for(int n = 0; n < 4; n++) begin
                    re += dut_re[i][4 + n] * h_re[n][j] - dut_im[i][4 + n] * h_im[n][j];
                    im += dut_re[i][4 + n] * h_im[n][j] + dut_im[i][4 + n] * h_re[n][j];
                end
                check_qhh("Q^H x H re", m, i, j, re, gold_re[i][j]);
                check_qhh("Q^H x H im", m, i, j, im, gold_im[i][j]);
            end
        end
    endtask

    task automatic check();
        int out_cnt, matrix_num, m, c;
        real r_error_mean, qhh_error_mean, lsb;

        matrix_num = H_RE.size() / 4;

        while(out_cnt < matrix_num * 8) begin
            @(negedge clk);
            if(out_valid === 1'b1) begin
                // Expected position from the count, because out_k and out_col may be wrong themselves
                m = out_cnt / 8;
                c = out_cnt % 8;

                if(out_k !== m % 255 || out_col !== c) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d: Exp k %0d, column %0d, Got k %0d, column %0d", out_cnt, m % 255, c, out_k, out_col);
                    $display("=============================================================");
                    $fatal();
                end

                // An unknown bit would turn into 0 in the conversion to real
                if($isunknown({out_re, out_im})) begin
                    $display("=============================================================");
                    $display("    [ERROR] matrix %0d, k = %0d, column %0d: output is unknown", m, m % 255, c);
                    $display("=============================================================");
                    $fatal();
                end

                lsb = (c < 4)? 1 / 64.0 : 1 / 256.0; // R in S2.6, Q^H in S0.8
                for(int i = 0; i < 4; i++) begin
                    dut_re[i][c] = $signed(out_re[9*i +: 9]) * lsb;
                    dut_im[i][c] = $signed(out_im[9*i +: 9]) * lsb;
                end

                if(c == 7) check_matrix(m);
                out_cnt++;
            end
        end

        r_error_mean = r_error_sum / (matrix_num * 16); // 4 real values on the diagonal, 6 complex values above it
        qhh_error_mean = qhh_error_sum / (matrix_num * 32); // 16 complex values
        if(r_error_mean > R_ERROR_MEAN || qhh_error_mean > QHH_ERROR_MEAN) begin
            $display("=============================================================");
            $display("    [ERROR] Mean error of R is %.3f LSB, the limit is %.3f LSB", r_error_mean, R_ERROR_MEAN);
            $display("    [ERROR] Mean error of Q^H x H is %.3f LSB, the limit is %.3f LSB", qhh_error_mean, QHH_ERROR_MEAN);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("              [SUCCESS] All %0d MATRICES PASS                ", matrix_num);
        $display("        R error:       max %.3f LSB, mean %.3f LSB           ", r_error_max, r_error_mean);
        $display("        Q^H x H error: max %.3f LSB, mean %.3f LSB           ", qhh_error_max, qhh_error_mean);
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

    // Range of the output format S2.6
    function automatic real limit(input real value);
        if(value > 255 / 64.0) return 255 / 64.0;
        else if(value < -4.0) return -4.0;
        else return value;
    endfunction

    // Fills h_re, h_im with matrix m and gold_re, gold_im with its R. Gram-Schmidt gives the same R as the rotations of the
    // DUT, because there is only one R with a positive diagonal.
    function automatic void qrd_gold(input int m);
        real q_re [0:3][0:3], q_im [0:3][0:3];
        real length;

        for(int i = 0; i < 4; i++) begin
            for(int j = 0; j < 4; j++) begin
                h_re[i][j] = $signed(H_RE[4*m + j][9*i +: 9]) / 64.0; // S2.6
                h_im[i][j] = $signed(H_IM[4*m + j][9*i +: 9]) / 64.0;
                gold_re[i][j] = 0;
                gold_im[i][j] = 0;
            end
        end
        q_re = h_re;
        q_im = h_im;

        for(int j = 0; j < 4; j++) begin
            // (1) The diagonal of R is the length of column j, and column j gets the length 1
            length = 0;
            for(int i = 0; i < 4; i++) length += q_re[i][j] * q_re[i][j] + q_im[i][j] * q_im[i][j];
            length = $sqrt(length);
            gold_re[j][j] = length;
            for(int i = 0; i < 4; i++) begin
                q_re[i][j] /= length;
                q_im[i][j] /= length;
            end

            // (2) R[j][n] = q(j)^H x column n, the part of column n in the direction of q(j). This part is taken away.
            for(int n = j + 1; n < 4; n++) begin
                for(int i = 0; i < 4; i++) begin
                    gold_re[j][n] += q_re[i][j] * q_re[i][n] + q_im[i][j] * q_im[i][n];
                    gold_im[j][n] += q_re[i][j] * q_im[i][n] - q_im[i][j] * q_re[i][n];
                end
                for(int i = 0; i < 4; i++) begin
                    q_re[i][n] -= q_re[i][j] * gold_re[j][n] - q_im[i][j] * gold_im[j][n];
                    q_im[i][n] -= q_re[i][j] * gold_im[j][n] + q_im[i][j] * gold_re[j][n];
                end
            end
        end
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_k, out_col, out_re, out_im} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
