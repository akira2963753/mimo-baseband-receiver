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
    output logic [1:0] in_tx,
    output logic [7:0] in_k,
    output logic [35:0] in_y_re, // 4 x S3.5, RX antenna i at [9*i +: 9]
    output logic [35:0] in_y_im,

    input out_valid,
    input [1:0] out_tx,
    input [7:0] out_k,
    input [35:0] out_h_re, // 4 x S2.6, RX antenna i at [9*i +: 9]
    input [35:0] out_h_im
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 2.496;  // 400 MHz
    localparam TIMEOUT = 10000000;
    localparam real ERROR_MAX = 1.0; // LSB, SPEC 3.4
    localparam real ERROR_MEAN = 0.5;
    localparam IN_INTERVAL = 5; // cycles between two inputs, SPEC 2.10
    localparam OUT_INTERVAL = 4; // SPEC 3.4
    localparam LATENCY_MAX = 24; // from in_k = 254 to out_k = 254
    int seed;
    int fd;

    bit [35:0] Y_RE [$];
    bit [35:0] Y_IM [$];

    real gold_re [0:3][0:254];  // [antenna][k], H of one pilot symbol
    real gold_im [0:3][0:254];
    real error_max, error_sum;

    int cycle; // counts the rising edges, so it is stable at the falling edges
    int last_in_cycle [$]; // when in_k = 254 of every symbol was sent

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    always @(posedge clk) cycle++;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_tx = '0;
        in_k = '0;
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
    //                       Input Loading Task
    //=============================================================

    task load_input_file();
        bit [71:0] word;

        fd = $fopen("../00_TESTBED/src/y.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("             [ERROR] Cannot open input file y.hex            ");
            $display("=============================================================");
            $fatal();            
        end

        // 一直拿輸入資料進 QUEUE 直到沒有
        while($fscanf(fd, "%h", word) == 1) begin
            Y_RE.push_back(word[71:36]);
            Y_IM.push_back(word[35:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d vectors]    ", Y_RE.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                          Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_tx = 'x;
        in_k = 'x;
        in_y_re = 'x;
        in_y_im = 'x;
    endtask

    // Symbols follow each other without the CP gap, which is faster than the real input
    task automatic driver();
        int in_cnt, gap_max, gap;

        while(in_cnt < Y_RE.size()) begin

            if(in_cnt % 256 == 0) gap_max = $urandom_range(0, 2);

            in_valid = 1'b1;
            in_tx = in_cnt / 256;
            in_k = in_cnt % 256;
            in_y_re = Y_RE[in_cnt];
            in_y_im = Y_IM[in_cnt];
            if(in_cnt % 256 == 254) last_in_cycle.push_back(cycle);
            in_cnt++;
            @(negedge clk);

            // One long gap in a while, so the design cannot rely on a steady input
            gap = ($urandom_range(0, 255) == 0)? 40 : $urandom_range(0, gap_max);
            drive_idle();
            repeat(IN_INTERVAL - 1 + gap) @(negedge clk);
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    // Compares one real value with the golden, in LSB of S2.6
    task automatic check_error(
        input string part,
        input int symbol, k, a,
        input real dut, gold
    );
        real error;

        error = (dut - gold) * 64;
        if(error < 0) error = -error;

        if(error > ERROR_MAX) begin
            $display("=============================================================");
            $display("    [ERROR] symbol %0d, k = %0d, antenna %0d, %s: Exp %f, Got %f", symbol, k, a, part, gold, dut);
            $display("=============================================================");
            $fatal();
        end

        if(error > error_max) error_max = error;
        error_sum += error;
    endtask

    task automatic check();
        int out_cnt, out_num, symbol, k, last_out_cycle, latency, latency_max;
        real error_mean;

        out_num = Y_RE.size() / 256 * 255; // k = 255 has no output

        while(out_cnt < out_num) begin
            @(negedge clk);
            if(out_valid === 1'b1) begin
                // Expected position from the count, because out_tx and out_k may be wrong themselves
                symbol = out_cnt / 255;
                k = out_cnt % 255;

                if(out_tx !== symbol % 4 || out_k !== k) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d: Exp tx %0d, k %0d, Got tx %0d, k %0d", out_cnt, symbol[1:0], k, out_tx, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                if(out_cnt > 0 && cycle - last_out_cycle < OUT_INTERVAL) begin
                    $display("=============================================================");
                    $display("    [ERROR] symbol %0d, k = %0d: only %0d cycles after the last output", symbol, k, cycle - last_out_cycle);
                    $display("=============================================================");
                    $fatal();
                end
                last_out_cycle = cycle;

                if(k == 254) begin
                    latency = cycle - last_in_cycle.pop_front();
                    if(latency > latency_max) latency_max = latency;
                    if(latency > LATENCY_MAX) begin
                        $display("=============================================================");
                        $display("    [ERROR] symbol %0d: latency is %0d cycles, the limit is %0d cycles", symbol, latency, LATENCY_MAX);
                        $display("=============================================================");
                        $fatal();
                    end
                end

                // An unknown bit would turn into 0 in the conversion to real
                if($isunknown({out_h_re, out_h_im})) begin
                    $display("=============================================================");
                    $display("    [ERROR] symbol %0d, k = %0d: out_h is unknown", symbol, k);
                    $display("=============================================================");
                    $fatal();
                end

                if(k == 0) che_gold(symbol);

                for(int a = 0; a < 4; a++) begin
                    check_error("re", symbol, k, a, $signed(out_h_re[9*a +: 9]) / 64.0, gold_re[a][k]);
                    check_error("im", symbol, k, a, $signed(out_h_im[9*a +: 9]) / 64.0, gold_im[a][k]);
                end
                out_cnt++;
            end
        end

        error_mean = error_sum / (out_num * 8); // 4 antennas x (re, im)
        if(error_mean > ERROR_MEAN) begin
            $display("=============================================================");
            $display("    [ERROR] Mean error is %.3f LSB, the limit is %.3f LSB", error_mean, ERROR_MEAN);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("              [SUCCESS] All %0d OUTPUT PASS                  ", out_num);
        $display("            Error: max %.3f LSB, mean %.3f LSB               ", error_max, error_mean);
        $display("            Latency: %0d cycles                              ", latency_max);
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

    // (1) Divide: g(k) = Y(k) / X(k) of antenna a, k even. X = sqrt(0.8) x (1 - 3j) or sqrt(0.8) x (3 - j), energy 8

    function automatic void pilot_gold(
        input int symbol, k, a,
        output real g_re, g_im
    );
        real yr, yi;

        yr = $signed(Y_RE[256*symbol + k][9*a +: 9]) / 32.0; // S3.5
        yi = $signed(Y_IM[256*symbol + k][9*a +: 9]) / 32.0; // S3.5

        if(k % 4 == 0) begin
            g_re = (yr - 3*yi) * $sqrt(0.8) / 8;
            g_im = (3*yr + yi) * $sqrt(0.8) / 8;
        end
        else begin
            g_re = (3*yr - yi) * $sqrt(0.8) / 8;
            g_im = (yr + 3*yi) * $sqrt(0.8) / 8;
        end
    endfunction

    // Fills gold_re and gold_im with all 255 subcarriers of one pilot symbol
    function automatic void che_gold(input int symbol);
        real g_re [0:254], g_im [0:254]; // only even k is used
        real s_re [0:254], s_im [0:254];

        for(int a = 0; a < 4; a++) begin
            for(int k = 0; k <= 254; k += 2) pilot_gold(symbol, k, a, g_re[k], g_im[k]);

            // (2) Smooth, the first and the last pilot have only one neighbour and stay as they are
            s_re = g_re;
            s_im = g_im;
            for(int k = 2; k <= 252; k += 2) begin
                s_re[k] = (g_re[k - 2] + 2*g_re[k] + g_re[k + 2]) / 4;
                s_im[k] = (g_im[k - 2] + 2*g_im[k] + g_im[k + 2]) / 4;
            end

            // (3) Interpolate
            for(int k = 0; k <= 254; k++) begin
                gold_re[a][k] = limit((k % 2 == 0)? s_re[k] : (s_re[k - 1] + s_re[k + 1]) / 2);
                gold_im[a][k] = limit((k % 2 == 0)? s_im[k] : (s_im[k - 1] + s_im[k + 1]) / 2);
            end
        end
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_tx, out_k, out_h_re, out_h_im} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
