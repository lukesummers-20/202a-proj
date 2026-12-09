// File: rtl/sync_serial_communication_top.sv
// Contains: sync_serial_communication_top, tx_block, rx_block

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


// ----------------------------------------------------------------------------
// Transmitter: parallel-to-serial conversion with gated serial clock
// ----------------------------------------------------------------------------
module tx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic [63:0] data_in,
    input  logic [2:0]  sel,
    output logic        serial_out,
    output logic        done,
    output logic        serial_clk
);

    function automatic logic [6:0] width_of (input logic [2:0] s);
        case (s)
            3'h1:    width_of = 7'd8;
            3'h2:    width_of = 7'd16;
            3'h3:    width_of = 7'd32;
            3'h4:    width_of = 7'd64;
            default: width_of = 7'd0;
        endcase
    endfunction

    logic [63:0] shift_reg;
    logic [6:0]  nbits_r;
    logic [6:0]  cnt;
    logic        active;
    logic        started;
    logic        en_l;

    wire [6:0] nbits = width_of(sel);

    // Serialization control
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            serial_out <= 1'b0;
            done       <= 1'b0;
            shift_reg  <= 64'h0;
            nbits_r    <= 7'd0;
            cnt        <= 7'd0;
            active     <= 1'b0;
            started    <= 1'b0;
        end
        else begin
            if (!started && (nbits != 7'd0)) begin
                started   <= 1'b1;
                active    <= 1'b1;
                shift_reg <= data_in;
                nbits_r   <= nbits;
                cnt       <= 7'd0;
                done      <= 1'b0;
            end
            else if (active) begin
                if (cnt == nbits_r) begin
                    active <= 1'b0;
                    done   <= 1'b1;
                end
                else begin
                    serial_out <= shift_reg[0];
                    shift_reg  <= shift_reg >> 1;
                    cnt        <= cnt + 7'd1;
                end
            end
        end
    end

    // Enable latched on the falling edge so the gated clock is glitch-free
    always_ff @(negedge clk or negedge reset_n) begin
        if (!reset_n)
            en_l <= 1'b0;
        else
            en_l <= active;
    end

    // Gated serial clock: toggles at clk frequency only during transfer
    assign serial_clk = clk & en_l;

endmodule


// ----------------------------------------------------------------------------
// Receiver: serial-to-parallel reconstruction sampled on serial_clk
// ----------------------------------------------------------------------------
module rx_block (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        data_in,
    input  logic [2:0]  sel,
    input  logic        serial_clk,
    output logic [63:0] data_out,
    output logic        done
);

    function automatic logic [6:0] width_of (input logic [2:0] s);
        case (s)
            3'h1:    width_of = 7'd8;
            3'h2:    width_of = 7'd16;
            3'h3:    width_of = 7'd32;
            3'h4:    width_of = 7'd64;
            default: width_of = 7'd0;
        endcase
    endfunction

    logic [63:0] rx_reg;
    logic [63:0] nxt;
    logic [6:0]  rcnt;

    wire [6:0] nbits = width_of(sel);

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            data_out <= 64'h0;
            done     <= 1'b0;
            rx_reg   <= 64'h0;
            rcnt     <= 7'd0;
        end
        else begin
            done <= 1'b0;
            if (serial_clk && (rcnt < nbits)) begin
                nxt       = rx_reg;
                nxt[rcnt] = data_in;
                rx_reg   <= nxt;
                rcnt     <= rcnt + 7'd1;
                if (rcnt == nbits - 7'd1) begin
                    data_out <= nxt;
                    done     <= 1'b1;
                end
            end
        end
    end

endmodule
