// File: rtl/sync_serial_communication_top.sv
// Synchronous serial communication: tx_block, rx_block and top-level integration.

// ============================================================================
// Transmitter block
//   - Serializes 8/16/32/64 bits of data_in (LSB first) based on sel.
//   - serial_out changes on the falling edge of clk, so it is stable when
//     sampled by the receiver on the rising edge of serial_clk.
//   - serial_clk = clk gated by 'busy' (busy only changes on falling edges,
//     so the gated clock is glitch free). Held LOW when no data is sent.
// ============================================================================
module tx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic        serial_out,
    output logic        done,
    output logic        serial_clk
);

    logic        busy;
    logic        sent;
    logic [63:0] shreg;
    logic [6:0]  rem;

    function automatic logic [6:0] sel_width(input logic [2:0] s);
        case (s)
            3'h1:    sel_width = 7'd8;
            3'h2:    sel_width = 7'd16;
            3'h3:    sel_width = 7'd32;
            3'h4:    sel_width = 7'd64;
            default: sel_width = 7'd0;
        endcase
    endfunction

    assign serial_clk = clk & busy;

    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n) begin
            serial_out <= 1'b0;
            done       <= 1'b0;
            busy       <= 1'b0;
            sent       <= 1'b0;
            shreg      <= 64'h0;
            rem        <= 7'd0;
        end else begin
            done <= 1'b0;
            if (busy) begin
                if (rem == 7'd0) begin
                    // All bits have been presented and sampled
                    busy <= 1'b0;
                    done <= 1'b1;
                end else begin
                    serial_out <= shreg[0];
                    shreg      <= shreg >> 1;
                    rem        <= rem - 7'd1;
                end
            end else if (sel_width(sel) == 7'd0) begin
                // No valid transfer requested: allow a new transfer later
                sent <= 1'b0;
            end else if (!sent) begin
                // Start a new transfer with the width given by sel
                sent       <= 1'b1;
                busy       <= 1'b1;
                serial_out <= data_in[0];
                shreg      <= data_in >> 1;
                rem        <= sel_width(sel) - 7'd1;
            end
        end
    end

endmodule

// ============================================================================
// Receiver block
//   - Samples serial data on every rising edge of serial_clk.
//   - Reconstructs the received bits into a 64-bit word, masked by sel.
//   - 'done' pulses HIGH for one clk cycle after the last bit is captured.
// ============================================================================
module rx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        data_in,
    input  logic [2:0]  sel,
    input  logic        serial_clk,
    output logic [63:0] data_out,
    output logic        done
);

    logic [63:0] rxbuf;
    logic [6:0]  cnt;
    logic        rx_toggle;
    logic        prev_toggle;

    function automatic logic [6:0] sel_width(input logic [2:0] s);
        case (s)
            3'h1:    sel_width = 7'd8;
            3'h2:    sel_width = 7'd16;
            3'h3:    sel_width = 7'd32;
            3'h4:    sel_width = 7'd64;
            default: sel_width = 7'd0;
        endcase
    endfunction

    // Serial-clock domain: capture incoming bits
    always_ff @(posedge serial_clk or negedge reset_n) begin
        if (!reset_n) begin
            rxbuf     <= 64'h0;
            cnt       <= 7'd0;
            rx_toggle <= 1'b0;
        end else if (sel_width(sel) != 7'd0) begin
            rxbuf[cnt] <= data_in;
            if (cnt == sel_width(sel) - 7'd1) begin
                cnt       <= 7'd0;
                rx_toggle <= ~rx_toggle;
            end else begin
                cnt <= cnt + 7'd1;
            end
        end
    end

    // Output formatting based on sel
    always_comb begin
        case (sel)
            3'h1:    data_out = {56'h0, rxbuf[7:0]};
            3'h2:    data_out = {48'h0, rxbuf[15:0]};
            3'h3:    data_out = {32'h0, rxbuf[31:0]};
            3'h4:    data_out = rxbuf[63:0];
            default: data_out = 64'h0;
        endcase
    end

    // clk domain: generate one-cycle done pulse when a word completes
    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n) begin
            prev_toggle <= 1'b0;
            done        <= 1'b0;
        end else begin
            done        <= (rx_toggle != prev_toggle);
            prev_toggle <= rx_toggle;
        end
    end

endmodule

// ============================================================================
// Top level: sync_serial_communication_top
// ============================================================================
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

    tx_block u_tx (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (data_in),
        .sel        (sel),
        .serial_out (serial_out),
        .done       (tx_done),
        .serial_clk (serial_clk)
    );

    rx_block u_rx (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (serial_out),
        .sel        (sel),
        .serial_clk (serial_clk),
        .data_out   (data_out),
        .done       (done)
    );

endmodule
