module glitch_free_mux (
    input  logic clk1,
    input  logic clk2,
    input  logic sel,
    input  logic rst_n,
    output logic clkout
);

    // Synchronizers / sampled signals
    logic sel_c1;      // sel sampled in clk1 domain
    logic sel_c2;      // sel sampled in clk2 domain
    logic en2_c1;      // en2 sampled in clk1 domain
    logic en1_c2;      // en1 sampled in clk2 domain

    // Clock enables (change only while their own clock is low)
    logic en1;
    logic en2;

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

    // clk1 enable: turn on only when sel=0 and clk2 path is off;
    // turn off on the first clk1 cycle after sel goes high.
    always_ff @(negedge clk1 or negedge rst_n) begin
        if (!rst_n)
            en1 <= 1'b0;
        else
            en1 <= ~sel_c1 & ~en2_c1;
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

    // clk2 enable: turn on only when sel=1 and clk1 path is off;
    // turn off on the first clk2 cycle after sel goes low.
    always_ff @(negedge clk2 or negedge rst_n) begin
        if (!rst_n)
            en2 <= 1'b0;
        else
            en2 <= sel_c2 & ~en1_c2;
    end

    // ---------------- Output ----------------
    assign clkout = (clk1 & en1) | (clk2 & en2);

endmodule
