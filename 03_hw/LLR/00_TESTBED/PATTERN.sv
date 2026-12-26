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
    output logic [15:0] in_x, // layer i in [4*i +: 4]
    output logic [6:0] in_ped, // U1.6
    output logic [111:0] in_other, // U1.6, layer i, bit b (0: MSB) in [7*(4*i + b) +: 7]
    output logic [4:0] in_inv_n0, // U5.0

    input out_valid,
    input [6:0] out_k,
    input [79:0] out_llr // S3.1, layer i, bit b in [5*(4*i + b) +: 5]
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 0.624;  // 1.6 GHz
    localparam TIMEOUT = 10000000;
    localparam LATENCY_MAX = 8; // cycles, SPEC 5.4
    localparam real ERROR_MAX = 1.0; // LSB of S3.1, SPEC 5.4
    localparam real ERROR_MEAN = 0.5;
    int fd;
    int cycle_cnt;

    bit [15:0] X [$];
    bit [6:0] PED [$];
    bit [111:0] OTHER [$];
    bit [4:0] INV_N0 [$];
    int in_cycle [$]; // cycle of every vector that was sent

    real gold [0:3][0:3]; // LLRs of the vector that is checked
    real error_max, error_sum;

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    always @(posedge clk) cycle_cnt++;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_k = '0;
        in_x = '0;
        in_ped = '0;
        in_other = '0;
        in_inv_n0 = '0;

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
        bit [139:0] word;

        fd = $fopen("../00_TESTBED/src/det.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("            [ERROR] Cannot open input file det.hex           ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) begin
            INV_N0.push_back(word[139:135]);
            X.push_back(word[134:119]);
            PED.push_back(word[118:112]);
            OTHER.push_back(word[111:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d vectors]    ", X.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_k = 'x;
        in_x = 'x;
        in_ped = 'x;
        in_other = 'x;
        in_inv_n0 = 'x;
    endtask

    // Some symbols have no gap at all, the others 0 to gap_max idle cycles
    task automatic driver();
        int gap_max;

        for(int n = 0; n < X.size(); n++) begin
            if(n % 122 == 0) gap_max = 2 * $urandom_range(0, 2);

            in_valid = 1'b1;
            in_k = n % 122;
            in_x = X[n];
            in_ped = PED[n];
            in_other = OTHER[n];
            in_inv_n0 = INV_N0[n];
            in_cycle.push_back(cycle_cnt);
            @(negedge clk);
            drive_idle();
            repeat($urandom_range(0, gap_max)) @(negedge clk);
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    task automatic check();
        int out_cnt, vector_num, latency;
        logic signed [4:0] dut;
        real error, error_mean;

        vector_num = X.size();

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
                if($isunknown(out_llr)) begin
                    $display("=============================================================");
                    $display("    [ERROR] vector %0d, k = %0d: output is unknown", out_cnt, out_k);
                    $display("=============================================================");
                    $fatal();
                end

                if(in_cycle.size() == 0) begin
                    $display("=============================================================");
                    $display("    [ERROR] Output %0d comes before its input", out_cnt);
                    $display("=============================================================");
                    $fatal();
                end

                latency = cycle_cnt - in_cycle.pop_front();
                if(latency > LATENCY_MAX) begin
                    $display("=============================================================");
                    $display("    [ERROR] vector %0d: latency is %0d cycles, the limit is %0d", out_cnt, latency, LATENCY_MAX);
                    $display("=============================================================");
                    $fatal();
                end

                llr_gold(out_cnt);
                for(int i = 0; i < 4; i++) begin
                    for(int b = 0; b < 4; b++) begin
                        dut = out_llr[5*(4*i + b) +: 5];
                        error = dut - gold[i][b] * 2; // in LSB of S3.1
                        if(error < 0) error = -error;
                        if(error > ERROR_MAX) begin
                            $display("=============================================================");
                            $display("    [ERROR] vector %0d, k = %0d, layer %0d, bit %0d: Exp %f, Got %f", out_cnt, out_k, i, b, gold[i][b], dut / 2.0);
                            $display("=============================================================");
                            $fatal();
                        end
                        if(error > error_max) error_max = error;
                        error_sum += error;
                    end
                end
                out_cnt++;
            end
        end

        error_mean = error_sum / (vector_num * 16);
        if(error_mean > ERROR_MEAN) begin
            $display("=============================================================");
            $display("    [ERROR] Mean error is %.3f LSB, the limit is %.3f LSB", error_mean, ERROR_MEAN);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("               [SUCCESS] All %0d VECTORS PASS                ", vector_num);
        $display("        Error:   max %.3f LSB, mean %.3f LSB                 ", error_max, error_mean);
        $display("        Latency: %0d cycles                                  ", latency);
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

    // Fills gold with the 16 LLRs of vector n
    function automatic void llr_gold(input int n);
        logic [3:0] symbol;
        int gray;
        real size;

        for(int i = 0; i < 4; i++) begin
            symbol = X[n][4*i +: 4];
            gray = symbol ^ (symbol >> 1);
            for(int b = 0; b < 4; b++) begin
                size = (OTHER[n][7*(4*i + b) +: 7] - PED[n]) / 64.0 * INV_N0[n];
                if(size > 7.5) size = 7.5;
                gold[i][b] = (gray[3-b])? -size : size; // bit 0 is the MSB
            end
        end
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_k, out_llr} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
