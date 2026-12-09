// File: rtl/sync_serial_communication_top.sv
// Top-level synchronous serial communication: tx_block + rx_block

// ---------------------------------------------------------------------------
// Transmitter block
// - Serializes data_in (LSB first) according to sel
// - Serial data changes on the falling edge of clk
// - serial_clk = clk gated by a latch-based enable (glitch-free gating)
// - serial_clk pulses (positive edges) occur during each bit's transfer
// ---------------------------------------------------------------------------
module tx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic        serial_out,
    output logic        done,
    output logic        serial_clk
);

    logic [6:0]  nbits;
    logic [63:0] shift_reg;
    logic [6:0]  bits_left;
    logic        busy;
    logic        tx_vld;     // high while serial_out carries a bit to be sampled
    logic        clk_en;     // latched clock enable

    // Bit count decode from sel
    always_comb begin
        case (sel)
            3'h1:    nbits = 7'd8;
            3'h2:    nbits = 7'd16;
            3'h3:    nbits = 7'd32;
            3'h4:    nbits = 7'd64;
            default: nbits = 7'd0;   // 3'h0 and invalid values
        endcase
    end

    // Serialization control (falling edge of clk)
    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n) begin
            shift_reg  <= '0;
            bits_left  <= '0;
            busy       <= 1'b0;
            done       <= 1'b0;
            serial_out <= 1'b0;
            tx_vld     <= 1'b0;
        end
        else if (!busy && !done && (nbits != 7'd0)) begin
            // Start a transaction
            shift_reg  <= data_in;
            bits_left  <= nbits;
            busy       <= 1'b1;
            serial_out <= 1'b0;
            tx_vld     <= 1'b0;
        end
        else if (busy && (bits_left != 7'd0)) begin
            // Output next bit (LSB first)
            serial_out <= shift_reg[0];
            shift_reg  <= shift_reg >> 1;
            bits_left  <= bits_left - 7'd1;
            tx_vld     <= 1'b1;
        end
        else if (busy) begin
            // All bits sent and sampled; finish transaction
            busy       <= 1'b0;
            done       <= 1'b1;
            serial_out <= 1'b0;
            tx_vld     <= 1'b0;
        end
    end

    // Clock enable latch: transparent while clk is LOW
    always_latch begin
        if (!reset_n)
            clk_en = 1'b0;
        else if (!clk)
            clk_en = tx_vld;
    end

    // Gated serial clock: runs at clk frequency only during transfer
    assign serial_clk = clk & clk_en;

endmodule


// ---------------------------------------------------------------------------
// Receiver block
// - Samples serial data on each positive edge of serial_clk
// - Reconstructs data_out according to sel
// - done is a one-clk-cycle pulse after the last bit is captured
// ---------------------------------------------------------------------------
module rx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        data_in,
    input  logic [2:0]  sel,
    input  logic        serial_clk,
    output logic [63:0] data_out,
    output logic        done
);

    logic [6:0]  nbits;
    logic [63:0] rx_sr;
    logic [6:0]  rcvd;
    logic        complete;
    logic        done_sent;

    // Bit count decode from sel
    always_comb begin
        case (sel)
            3'h1:    nbits = 7'd8;
            3'h2:    nbits = 7'd16;
            3'h3:    nbits = 7'd32;
            3'h4:    nbits = 7'd64;
            default: nbits = 7'd0;
        endcase
    end

    // Capture serial bits on serial_clk
    always_ff @(posedge serial_clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_sr    <= '0;
            rcvd     <= '0;
            complete <= 1'b0;
        end
        else if (!complete && (nbits != 7'd0)) begin
            rx_sr[rcvd[5:0]] <= data_in;   // LSB first
            rcvd             <= rcvd + 7'd1;
            if (rcvd == (nbits - 7'd1))
                complete <= 1'b1;
        end
    end

    // Reconstruct parallel output based on sel
    always_comb begin
        case (sel)
            3'h1:    data_out = {56'h0, rx_sr[7:0]};
            3'h2:    data_out = {48'h0, rx_sr[15:0]};
            3'h3:    data_out = {32'h0, rx_sr[31:0]};
            3'h4:    data_out = rx_sr[63:0];
            default: data_out = 64'h0;
        endcase
    end

    // One-cycle done pulse in clk domain
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            done      <= 1'b0;
            done_sent <= 1'b0;
        end
        else begin
            done <= 1'b0;
            if (complete && !done_sent) begin
                done      <= 1'b1;
                done_sent <= 1'b1;
            end
        end
    end

endmodule


// ---------------------------------------------------------------------------
// Top-level: sync_serial_communication_top
// ---------------------------------------------------------------------------
module sync_serial_communication_top (
    input  logic        clk,
    input  logic        reset_n,
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic [63:0] data_out,
    output logic        done
);

    logic serial_out;
    logic serial_clk;
    logic tx_done;

    tx_block u_tx_block (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (data_in),
        .sel        (sel),
        .serial_out (serial_out),
        .done       (tx_done),
        .serial_clk (serial_clk)
    );

    rx_block u_rx_block (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (serial_out),
        .sel        (sel),
        .serial_clk (serial_clk),
        .data_out   (data_out),
        .done       (done)
    );

endmodule
