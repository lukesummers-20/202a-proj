// rtl/wishbone_to_ahb_bridge.sv
// Wishbone (classic, single-transfer) to AHB-Lite bridge.
// Single outstanding transaction, SINGLE bursts only (hburst = 3'b000).
// All sequential logic is clocked by hclk; clk_i is assumed to be the same
// synchronous clock domain as hclk (no CDC is implemented).
// Reset is active-low on both rst_i (Wishbone side) and hreset_n (AHB side).

module wishbone_to_ahb_bridge (
    // Wishbone side
    input  logic        clk_i,
    input  logic        rst_i,
    input  logic        cyc_i,
    input  logic        stb_i,
    input  logic [3:0]  sel_i,
    input  logic        we_i,
    input  logic [31:0] addr_i,
    input  logic [31:0] data_i,
    output logic [31:0] data_o,
    output logic        ack_o,

    // AHB side
    input  logic        hclk,
    input  logic        hreset_n,
    input  logic [31:0] hrdata,
    input  logic [1:0]  hresp,
    input  logic        hready,
    output logic [1:0]  htrans,
    output logic [2:0]  hsize,
    output logic [2:0]  hburst,
    output logic        hwrite,
    output logic [31:0] haddr,
    output logic [31:0] hwdata
);

    // AHB HTRANS encodings
    localparam logic [1:0] HTRANS_IDLE   = 2'b00;
    localparam logic [1:0] HTRANS_BUSY   = 2'b01;
    localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
    localparam logic [1:0] HTRANS_SEQ    = 2'b11;

    // AHB HSIZE encodings
    localparam logic [2:0] HSIZE_BYTE = 3'b000;
    localparam logic [2:0] HSIZE_HWRD = 3'b001;
    localparam logic [2:0] HSIZE_WORD = 3'b010;

    // Transfer FSM states
    typedef enum logic [1:0] {
        S_IDLE = 2'd0,   // Waiting for Wishbone request
        S_ADDR = 2'd1,   // NONSEQ address phase, waiting for hready
        S_DATA = 2'd2    // Data phase, waiting for hready
    } state_t;

    state_t state;

    // Internal registered outputs
    logic [1:0]  htrans_r;
    logic [2:0]  hsize_r;
    logic        hwrite_r;
    logic [31:0] haddr_r;
    logic [31:0] hwdata_r;
    logic [31:0] data_o_r;
    logic        ack_r;

    // Combinational decode of sel_i into AHB size and aligned address
    logic        sel_valid;
    logic [2:0]  size_c;
    logic [31:0] addr_c;

    always_comb begin
        sel_valid = 1'b1;
        size_c    = HSIZE_WORD;
        addr_c    = {addr_i[31:2], 2'b00};

        case (sel_i)
            4'b1111: begin                       // word
                size_c = HSIZE_WORD;
                addr_c = {addr_i[31:2], 2'b00};
            end
            4'b0011: begin                       // halfword, lower
                size_c = HSIZE_HWRD;
                addr_c = {addr_i[31:2], 2'b00};
            end
            4'b1100: begin                       // halfword, upper
                size_c = HSIZE_HWRD;
                addr_c = {addr_i[31:2], 2'b10};
            end
            4'b0001: begin                       // byte lane 0
                size_c = HSIZE_BYTE;
                addr_c = {addr_i[31:2], 2'b00};
            end
            4'b0010: begin                       // byte lane 1
                size_c = HSIZE_BYTE;
                addr_c = {addr_i[31:2], 2'b01};
            end
            4'b0100: begin                       // byte lane 2
                size_c = HSIZE_BYTE;
                addr_c = {addr_i[31:2], 2'b10};
            end
            4'b1000: begin                       // byte lane 3
                size_c = HSIZE_BYTE;
                addr_c = {addr_i[31:2], 2'b11};
            end
            default: begin                       // invalid / conflicting / empty sel
                sel_valid = 1'b0;
                size_c    = HSIZE_WORD;
                addr_c    = {addr_i[31:2], 2'b00};
            end
        endcase
    end

    // Main sequential logic
    // Little-endian lane mapping: Wishbone byte lane i (sel_i[i]) is data bits
    // [8*i+7:8*i], which is identical to the AHB little-endian lane convention,
    // so data is placed on and taken from the same lanes without swapping.
    always_ff @(posedge hclk) begin
        if (!rst_i || !hreset_n) begin
            state    <= S_IDLE;
            htrans_r <= HTRANS_IDLE;
            hsize_r  <= HSIZE_WORD;
            hwrite_r <= 1'b0;
            haddr_r  <= 32'd0;
            hwdata_r <= 32'd0;
            data_o_r <= 32'd0;
            ack_r    <= 1'b0;
        end
        else begin
            ack_r <= 1'b0;   // ack_o is a single-cycle pulse

            case (state)
                S_IDLE: begin
                    htrans_r <= HTRANS_IDLE;
                    // Guard with !ack_r so a request still held during the
                    // acknowledge cycle is not re-issued.
                    if (cyc_i && stb_i && !ack_r) begin
                        if (sel_valid) begin
                            haddr_r  <= addr_c;
                            hsize_r  <= size_c;
                            hwrite_r <= we_i;
                            hwdata_r <= data_i;
                            htrans_r <= HTRANS_NONSEQ;
                            state    <= S_ADDR;
                        end
                        else begin
                            // Invalid byte selection: complete the Wishbone
                            // cycle without touching the AHB bus, so no
                            // unintended data is written.
                            data_o_r <= 32'd0;
                            ack_r    <= 1'b1;
                        end
                    end
                end

                S_ADDR: begin
                    // Address and control are held until the slave accepts
                    // the address phase (hready high).
                    if (hready) begin
                        htrans_r <= HTRANS_IDLE;
                        state    <= S_DATA;
                    end
                end

                S_DATA: begin
                    // Wait for the data phase to complete.
                    if (hready) begin
                        if (!hwrite_r)
                            data_o_r <= hrdata;
                        ack_r <= 1'b1;
                        state <= S_IDLE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    // Output assignments
    assign htrans = htrans_r;
    assign hsize  = hsize_r;
    assign hburst = 3'b000;          // SINGLE only
    assign hwrite = hwrite_r;
    assign haddr  = haddr_r;
    assign hwdata = hwdata_r;
    assign data_o = data_o_r;
    assign ack_o  = ack_r;

    // Unused inputs (kept for interface compatibility; hresp error handling
    // is not reported because classic Wishbone here has no error output)
    logic unused_ok;
    assign unused_ok = ^{clk_i, hresp};

endmodule
