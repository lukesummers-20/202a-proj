// File: rtl/sync_serial_communication_top.sv
// Synchronous serial communication: tx_block, rx_block, and top-level integration.

module tx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic        serial_out,
    output logic        done,
    output logic        serial_clk
);

    logic [63:0] tx_shift;
    logic [6:0]  tx_cnt;
    logic [6:0]  tx_width;
    logic        tx_busy;
    logic        started;
    logic        gate;

    function automatic logic [6:0] sel_width(input logic [2:0] s);
        case (s)
            3'h1:    sel_width = 7'd8;
            3'h2:    sel_width = 7'd16;
            3'h3:    sel_width = 7'd32;
            3'h4:    sel_width = 7'd64;
            default: sel_width = 7'd0;
        endcase
    endfunction

    // Control and parallel-to-serial shift logic (rising edge)
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx_shift <= 64'h0;
            tx_cnt   <= 7'd0;
            tx_width <= 7'd0;
            tx_busy  <= 1'b0;
            started  <= 1'b0;
            done     <= 1'b0;
        end
        else if (!started) begin
            if (sel_width(sel) != 7'd0) begin
                started  <= 1'b1;
                tx_busy  <= 1'b1;
                tx_shift <= data_in;
                tx_cnt   <= 7'd0;
                tx_width <= sel_width(sel);
            end
        end
        else if (tx_busy) begin
            tx_cnt   <= tx_cnt + 7'd1;
            tx_shift <= tx_shift >> 1;
            if (tx_cnt == tx_width - 7'd1) begin
                tx_busy <= 1'b0;
                done    <= 1'b1;
            end
        end
    end

    // Serial data and clock-gate enable change on falling edge so that
    // data is stable at the rising edge sampled by the receiver.
    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n) begin
            serial_out <= 1'b0;
            gate       <= 1'b0;
        end
        else begin
            serial_out <= tx_busy ? tx_shift[0] : 1'b0;
            gate       <= tx_busy;
        end
    end

    // Gated serial clock: toggles with clk only while transmitting, held low otherwise
    assign serial_clk = clk & gate;

endmodule


module rx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        data_in,
    input  logic [2:0]  sel,
    input  logic        serial_clk,
    output logic [63:0] data_out,
    output logic        done
);

    logic [63:0] rx_shift;
    logic [6:0]  rx_cnt;

    function automatic logic [6:0] sel_width(input logic [2:0] s);
        case (s)
            3'h1:    sel_width = 7'd8;
            3'h2:    sel_width = 7'd16;
            3'h3:    sel_width = 7'd32;
            3'h4:    sel_width = 7'd64;
            default: sel_width = 7'd0;
        endcase
    endfunction

    // Sample one bit per serial_clk rising edge
    always_ff @(posedge serial_clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_shift <= 64'h0;
            rx_cnt   <= 7'd0;
            done     <= 1'b0;
        end
        else if (!done && (sel_width(sel) != 7'd0)) begin
            rx_shift[rx_cnt] <= data_in;
            rx_cnt           <= rx_cnt + 7'd1;
            if (rx_cnt == sel_width(sel) - 7'd1)
                done <= 1'b1;
        end
    end

    // Output is valid only when reception is complete; zero otherwise
    assign data_out = done ? rx_shift : 64'h0;

endmodule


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
