// rtl/glitch_free_mux.sv
// Glitch-free two-clock multiplexer for synchronous clocks.
//
// Each clock has an enable flop in its own domain. The enable is captured
// by a latch that is transparent while its clock is low, so the AND gate
// (clk & en_latch) cannot produce runt pulses. Handshake flags are passed
// across domains through two-flop synchronizers, which guarantees that one
// clock is fully disabled before the other is enabled.

module glitch_free_mux (
    input  logic clk1,
    input  logic clk2,
    input  logic sel,
    input  logic rst_n,
    output logic clkout
);

    // ------------------------------------------------------------------
    // clk1 domain
    // ------------------------------------------------------------------
    logic sel1;          // sel captured in clk1 domain
    logic en1;           // clk1 enable request
    logic off1;          // clk1 is disabled (flag for clk2 domain)
    logic off2_s1_m;     // clk2 "off" flag synchronizer, stage 1
    logic off2_s1;       // clk2 "off" flag synchronizer, stage 2
    logic en1_l;         // clock-gate latch for clk1

    always_ff @(posedge clk1 or negedge rst_n) begin
        if (!rst_n) begin
            sel1      <= 1'b0;
            en1       <= 1'b0;
            off1      <= 1'b1;
            off2_s1_m <= 1'b1;
            off2_s1   <= 1'b1;
        end else begin
            sel1      <= sel;
            // Enable clk1 only when sel selects clk1 and clk2 is confirmed off.
            en1       <= ~sel1 & (en1 | off2_s1);
            off1      <= ~en1;
            off2_s1_m <= off2;
            off2_s1   <= off2_s1_m;
        end
    end

    // Clock-gate latch for clk1: transparent while clk1 is low.
    always_latch begin
        if (!rst_n)
            en1_l = 1'b0;
        else if (!clk1)
            en1_l = en1;
    end

    // ------------------------------------------------------------------
    // clk2 domain
    // ------------------------------------------------------------------
    logic sel2;          // sel captured in clk2 domain
    logic en2;           // clk2 enable request
    logic off2;          // clk2 is disabled (flag for clk1 domain)
    logic off1_s2_m;     // clk1 "off" flag synchronizer, stage 1
    logic off1_s2;       // clk1 "off" flag synchronizer, stage 2
    logic en2_l;         // clock-gate latch for clk2

    always_ff @(posedge clk2 or negedge rst_n) begin
        if (!rst_n) begin
            sel2      <= 1'b0;
            en2       <= 1'b0;
            off2      <= 1'b1;
            off1_s2_m <= 1'b1;
            off1_s2   <= 1'b1;
        end else begin
            sel2      <= sel;
            // Enable clk2 only when sel selects clk2 and clk1 is confirmed off.
            en2       <= sel2 & (en2 | off1_s2);
            off2      <= ~en2;
            off1_s2_m <= off1;
            off1_s2   <= off1_s2_m;
        end
    end

    // Clock-gate latch for clk2: transparent while clk2 is low.
    always_latch begin
        if (!rst_n)
            en2_l = 1'b0;
        else if (!clk2)
            en2_l = en2;
    end

    // ------------------------------------------------------------------
    // Output clock
    // ------------------------------------------------------------------
    assign clkout = (clk1 & en1_l) | (clk2 & en2_l);

endmodule
