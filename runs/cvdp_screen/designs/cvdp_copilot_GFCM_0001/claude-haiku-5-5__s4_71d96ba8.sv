// glitch_free_mux.sv
// Glitch-free two-clock multiplexer for synchronous (fixed-phase) clocks.
//
// Each clock is gated by an enable that only changes while its own clock is low
// (enable flops are clocked on the falling edge), so the gated clock cannot
// produce runt pulses. The enables are handed off through a handshake:
//   - clk1 is disabled on the clk1 edge following a sel change.
//   - clk2 is enabled on the clk2 edge following the observation that clk1 is off.
//   - The reverse sequence is used for sel 1 -> 0.
// Asynchronous active-low reset forces both enables low, so clkout is held low.

module glitch_free_mux (
    input  logic clk1,
    input  logic clk2,
    input  logic sel,
    input  logic rst_n,
    output logic clkout
);

    // sel sampled into each clock domain (synchronizing to fixed-phase clocks)
    logic sel_c1;
    logic sel_c2;

    // enable state in each clock domain
    logic en1;        // clk1 enable (falling-edge clk1 flop)
    logic en2;        // clk2 enable (falling-edge clk2 flop)
    logic en2_c1;     // en2 observed in clk1 domain
    logic en1_c2;     // en1 observed in clk2 domain

    // ---------------- clk1 domain ----------------
    always_ff @(posedge clk1 or negedge rst_n) begin
        if (!rst_n) begin
            sel_c1 <= 1'b0;
            en2_c1 <= 1'b0;
        end else begin
            sel_c1 <= sel;
            en2_c1 <= en2;
        end
    end

    // clk1 enable changes only while clk1 is low
    always_ff @(negedge clk1 or negedge rst_n) begin
        if (!rst_n) begin
            en1 <= 1'b0;
        end else begin
            en1 <= ~sel_c1 & ~en2_c1;
        end
    end

    // ---------------- clk2 domain ----------------
    always_ff @(posedge clk2 or negedge rst_n) begin
        if (!rst_n) begin
            sel_c2 <= 1'b0;
            en1_c2 <= 1'b0;
        end else begin
            sel_c2 <= sel;
            en1_c2 <= en1;
        end
    end

    // clk2 enable changes only while clk2 is low
    always_ff @(negedge clk2 or negedge rst_n) begin
        if (!rst_n) begin
            en2 <= 1'b0;
        end else begin
            en2 <= sel_c2 & ~en1_c2;
        end
    end

    // ---------------- output ----------------
    // Enables are stable while their clock is high, so the gated outputs
    // cannot glitch when the source changes.
    assign clkout = (clk1 & en1) | (clk2 & en2);

endmodule
