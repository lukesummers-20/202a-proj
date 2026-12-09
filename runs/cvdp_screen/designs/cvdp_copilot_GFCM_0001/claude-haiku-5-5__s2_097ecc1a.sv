// glitch_free_mux.sv
// Glitch-free two-clock multiplexer for synchronous clocks with a fixed phase relationship.
//
// Each clock has an enable flag that is only allowed to change while its own clock is low
// (captured on the falling edge). Since the output is clk1 & en1 | clk2 & en2, an enable
// never changes while its clock is high, so no runt pulses or glitches are produced.
//
// Handshake (break-before-make):
//   - clk1 is enabled only when sel == 0 and clk2 is already disabled.
//   - clk2 is enabled only when sel == 1 and clk1 is already disabled.
// This guarantees that the two enables are never high at the same time.
//
// rst_n is asynchronous, active-low. While asserted, both enables are cleared,
// which drives clkout low.

module glitch_free_mux (
    input  logic clk1,
    input  logic clk2,
    input  logic rst_n,
    input  logic sel,     // 0 -> clk1, 1 -> clk2
    output logic clkout
);

    logic en1;   // clk1 gate enable, updated while clk1 is low
    logic en2;   // clk2 gate enable, updated while clk2 is low

    // clk1 enable: only assert when sel selects clk1 and clk2 gate is off
    always_ff @(negedge clk1 or negedge rst_n) begin
        if (!rst_n)
            en1 <= 1'b0;
        else
            en1 <= ~sel & ~en2;
    end

    // clk2 enable: only assert when sel selects clk2 and clk1 gate is off
    always_ff @(negedge clk2 or negedge rst_n) begin
        if (!rst_n)
            en2 <= 1'b0;
        else
            en2 <= sel & ~en1;
    end

    // Output: gated clocks ORed together. Enables change only while their
    // respective clock is low, so clkout cannot glitch.
    assign clkout = (clk1 & en1) | (clk2 & en2);

endmodule
