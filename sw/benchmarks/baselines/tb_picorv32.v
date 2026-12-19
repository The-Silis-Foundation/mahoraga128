// SPDX-License-Identifier: Apache-2.0
// PicoRV32 (RV32IM, ENABLE_FAST_MUL=1, ENABLE_DIV=1) 1-Cycle Sync BRAM Testbench
`timescale 1ns / 1ps

module tb_picorv32;
    reg clk = 0;
    reg resetn = 0;
    always #5 clk = ~clk;

    wire trap;
    wire mem_valid;
    wire mem_instr;
    reg  mem_ready = 0;
    wire [31:0] mem_addr;
    wire [31:0] mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mem_rdata = 0;

    picorv32 #(
        .ENABLE_COUNTERS(1),
        .ENABLE_COUNTERS64(0),
        .ENABLE_REGS_16_31(1),
        .ENABLE_REGS_DUALPORT(1),
        .TWO_STAGE_SHIFT(1),
        .BARREL_SHIFTER(1),
        .TWO_CYCLE_COMPARE(0),
        .TWO_CYCLE_ALU(0),
        .ENABLE_MUL(1),
        .ENABLE_FAST_MUL(1),
        .ENABLE_DIV(1),
        .ENABLE_IRQ(0),
        .ENABLE_TRACE(0)
    ) dut (
        .clk       (clk),
        .resetn    (resetn),
        .trap      (trap),
        .mem_valid (mem_valid),
        .mem_instr (mem_instr),
        .mem_ready (mem_ready),
        .mem_addr  (mem_addr),
        .mem_wdata (mem_wdata),
        .mem_wstrb (mem_wstrb),
        .mem_rdata (mem_rdata)
    );

    reg [31:0] mem [0:16383]; // 64 KiB unified sync BRAM
    integer i;
    reg [31:0] pkt_idx = 0;
    reg [31:0] pkt [0:2];

    initial begin
        for (i = 0; i < 16384; i = i + 1) mem[i] = 32'h00000000;
        $readmemh("build/arena/picorv32_fw.hex", mem);
        #25 resetn = 1;
    end

    always @(posedge clk) begin
        mem_ready <= 0;
        if (resetn && mem_valid && !mem_ready) begin
            mem_ready <= 1;
            if (mem_addr == 32'h90000000 && mem_wstrb != 4'b0) begin
                pkt[pkt_idx] <= mem_wdata;
                if (pkt_idx == 2) begin
                    $display("PICORV32_RESULT id=%0d cycles=%0d checksum=0x%08X", pkt[0], pkt[1], mem_wdata);
                    pkt_idx <= 0;
                end else begin
                    pkt_idx <= pkt_idx + 1;
                end
            end else if (mem_addr == 32'h90000004 && mem_wstrb != 4'b0) begin
                $display("PICORV32_DONE");
                $finish;
            end else begin
                mem_rdata <= mem[mem_addr[15:2]];
                if (mem_wstrb[0]) mem[mem_addr[15:2]][ 7: 0] <= mem_wdata[ 7: 0];
                if (mem_wstrb[1]) mem[mem_addr[15:2]][15: 8] <= mem_wdata[15: 8];
                if (mem_wstrb[2]) mem[mem_addr[15:2]][23:16] <= mem_wdata[23:16];
                if (mem_wstrb[3]) mem[mem_addr[15:2]][31:24] <= mem_wdata[31:24];
            end
        end
    end
endmodule
