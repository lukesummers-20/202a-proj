// File: rtl/sync_serial_communication_top.sv
// Synchronous serial communication: TX serializes data_in (LSB first) and
// generates a gated serial clock; RX samples serial data on serial_clk.

// ----------------------------------------------------------------------------
// Transmitter block
// ----------------------------------------------------------------------------
module tx_block (
    input  logic        clk,
    input  logic        reset_n,      // active-low asynchronous reset
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic        serial_out,
    output logic        done,
    output logic        serial_clk
);

    logic [63:0] masked;
    logic [6:0]  nbits;
    logic        valid;

    always_comb begin
        case (sel)
            3'h1: begin masked = {56'h0, data_in[7:0]};  nbits = 7'd8;  valid = 1'b1; end
            3'h2: begin masked = {48'h0, data_in[15:0]}; nbits = 7'd16; valid = 1'b1; end
            3'h3: begin masked = {32'h0, data_in[31:0]}; nbits = 7'd32; valid = 1'b1; end
            3'h4: begin masked = data_in[63:0];          nbits = 7'd64; valid = 1'b1; end
            default: begin masked = 64'h0;               nbits = 7'd0;  valid = 1'b0; end
        endcase
    end

    logic        started;
    logic        busy;
    logic [63:0] sh;
    logic [6:0]  rem;
    logic        en;
    logic        en_lat;

    // Control and data shifting on the falling edge so that serial_out is
    // stable at each rising edge of clk (when serial_clk pulses).
    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n) begin
            started    <= 1'b0;
            busy       <= 1'b0;
            sh         <= 64'h0;
            rem        <= 7'd0;
            en         <= 1'b0;
            serial_out <= 1'b0;
            done       <= 1'b0;
        end else if (!started) begin
            if (valid) begin
                started    <= 1'b1;
                busy       <= 1'b1;
                sh         <= masked >> 1;
                serial_out <= masked[0];
                rem        <= nbits - 7'd1;
                en         <= 1'b1;
            end
        end else if (busy) begin
            if (rem != 7'd0) begin
                serial_out <= sh[0];
                sh         <= sh >> 1;
                rem        <= rem - 7'd1;
            end else begin
                en   <= 1'b0;
                busy <= 1'b0;
                done <= 1'b1;
            end
        end
    end

    // Glitch-free clock gating: enable latched while clk is low.
    always_latch begin
        if (!clk)
            en_lat = en;
    end

    // Gated serial clock: runs at clk frequency during transfer, held low otherwise.
    assign serial_clk = clk & en_lat;

endmodule

// ----------------------------------------------------------------------------
// Receiver block
// ----------------------------------------------------------------------------
module rx_block (
    input  logic        clk,
    input  logic        reset_n,      // active-low asynchronous reset
    input  logic        data_in,
    input  logic [2:0]  sel,
    input  logic        serial_clk,
    output logic [63:0] data_out,
    output logic        done
);

    logic [6:0] nbits;
    logic [63:0] mask;

    always_comb begin
        case (sel)
            3'h1: begin nbits = 7'd8;  mask = 64'h0000_0000_0000_00FF; end
            3'h2: begin nbits = 7'd16; mask = 64'h0000_0000_0000_FFFF; end
            3'h3: begin nbits = 7'd32; mask = 64'h0000_0000_FFFF_FFFF; end
            3'h4: begin nbits = 7'd64; mask = 64'hFFFF_FFFF_FFFF_FFFF; end
            default: begin nbits = 7'd0; mask = 64'h0; end
        endcase
    end

    logic [63:0] rx_sh;
    logic [63:0] rx_next;
    logic [6:0]  rx_idx;
    logic        rx_evt;
    logic [63:0] data_out_r;

    always_comb begin
        rx_next = rx_sh;
        rx_next[rx_idx] = data_in;
    end

    // Bit capture on each serial_clk rising edge (serial_clk is only active
    // while data is being transmitted).
    always_ff @(posedge serial_clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_sh      <= 64'h0;
            rx_idx     <= 7'd0;
            rx_evt     <= 1'b0;
            data_out_r <= 64'h0;
        end else if (nbits != 7'd0) begin
            rx_sh <= rx_next;
            if (rx_idx == nbits - 7'd1) begin
                rx_idx     <= 7'd0;
                rx_evt     <= ~rx_evt;
                data_out_r <= rx_next & mask;
            end else begin
                rx_idx <= rx_idx + 7'd1;
            end
        end
    end

    // Convert the toggle event into a one-clk-cycle done pulse.
    logic evt_d;
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            evt_d <= 1'b0;
            done  <= 1'b0;
        end else begin
            evt_d <= rx_evt;
            done  <= rx_evt ^ evt_d;
        end
    end

    assign data_out = data_out_r;

endmodule

// ----------------------------------------------------------------------------
// Top level
// ----------------------------------------------------------------------------
module sync_serial_communication_top (
    input  logic        clk,
    input  logic        reset_n,      // active-low asynchronous reset
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic [63:0] data_out,
    output logic        done
);

    logic serial_line;
    logic serial_clk_line;
    logic tx_done;

    tx_block u_tx (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (data_in),
        .sel        (sel),
        .serial_out (serial_line),
        .done       (tx_done),
        .serial_clk (serial_clk_line)
    );

    rx_block u_rx (
        .clk        (clk),
        .reset_n    (reset_n),
        .data_in    (serial_line),
        .sel        (sel),
        .serial_clk (serial_clk_line),
        .data_out   (data_out),
        .done       (done)
    );

endmodule
