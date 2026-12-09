// glitch_free_mux.sv
// Glitch-free switching between two synchronous clocks.
//
// Each clock has an enable latch (transparent while its clock is low) that
// gates the clock. Switching is handshaked: a clock is enabled only after the
// other clock's enable has been observed low on a posedge of the enabling
// clock's domain. Since clk1 and clk2 are synchronous, the sampled enables are
// stable and the gated clocks never overlap.

module glitch_free_mux (
    input  logic clk1,    // input clock 1 (sel = 0)
    input  logic clk2,    // input clock 2 (sel = 1)
    input  logic sel,     // select: 0 -> clk1, 1 -> clk2
    input  logic rst_n,   // asynchronous active-low reset
    output logic clkout   // glitch-free output clock
);

    // ------------------------------------------------------------------
    // clk1 domain
    // ------------------------------------------------------------------
    logic sel1_q;     // sel sampled in clk1 domain
    logic en2_q1;     // clk2 enable sampled in clk1 domain
    logic en1_d;      // next enable for clk1
    logic en1_l;      // latched enable for clk1

    always_ff @(posedge clk1 or negedge rst_n) begin
        if (!rst_n) begin
            sel1_q <= 1'b0;
            en2_q1 <= 1'b0;
        end else begin
            sel1_q <= sel;
            en2_q1 <= en2_l;
        end
    end

    // clk1 may run only when sel selects clk1 and clk2 is confirmed disabled
    assign en1_d = ~sel1_q & ~en2_q1;

    always_latch begin
        if (!rst_n)
            en1_l = 1'b0;
        else if (!clk1)
            en1_l = en1_d;
    end

    // ------------------------------------------------------------------
    // clk2 domain
    // ------------------------------------------------------------------
    logic sel2_q;     // sel sampled in clk2 domain
    logic en1_q2;     // clk1 enable sampled in clk2 domain
    logic en2_d;      // next enable for clk2
    logic en2_l;      // latched enable for clk2

    always_ff @(posedge clk2 or negedge rst_n) begin
        if (!rst_n) begin
            sel2_q <= 1'b0;
            en1_q2 <= 1'b0;
        end else begin
            sel2_q <= sel;
            en1_q2 <= en1_l;
        end
    end

    // clk2 may run only when sel selects clk2 and clk1 is confirmed disabled
    assign en2_d = sel2_q & ~en1_q2;

    always_latch begin
        if (!rst_n)
            en2_l = 1'b0;
        else if (!clk2)
            en2_l = en2_d;
    end

    // ------------------------------------------------------------------
    // Output: gated clocks ORed together. Both enables are zero during
    // reset, so clkout is driven low.
    // ------------------------------------------------------------------
    assign clkout = (clk1 & en1_l) | (clk2 & en2_l);

endmodule
