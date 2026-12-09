module wishbone_to_ahb_bridge (
    // Wishbone side
    input  wire        clk_i,
    input  wire        rst_i,      // active-low
    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire [3:0]  sel_i,
    input  wire        we_i,
    input  wire [31:0] addr_i,
    input  wire [31:0] data_i,
    output reg  [31:0] data_o,
    output reg         ack_o,
    // AHB side
    input  wire        hclk,
    input  wire        hreset_n,   // active-low
    output reg  [1:0]  htrans,
    output reg  [2:0]  hsize,
    output wire [2:0]  hburst,
    output reg         hwrite,
    output reg  [31:0] haddr,
    output reg  [31:0] hwdata,
    input  wire [31:0] hrdata,
    input  wire [1:0]  hresp,
    input  wire        hready
);

    // AHB transfer types
    localparam [1:0] HTRANS_IDLE   = 2'b00;
    localparam [1:0] HTRANS_BUSY   = 2'b01;
    localparam [1:0] HTRANS_NONSEQ = 2'b10;
    localparam [1:0] HTRANS_SEQ    = 2'b11;

    // Internal FSM states
    localparam [1:0] ST_IDLE = 2'b00;
    localparam [1:0] ST_ADDR = 2'b01;
    localparam [1:0] ST_DATA = 2'b10;

    assign hburst = 3'b000; // SINGLE only

    reg [1:0] state;

    wire rst_n = rst_i & hreset_n;

    // ------------------------------------------------------------
    // Address fixing and size derivation from sel_i
    // ------------------------------------------------------------
    reg [31:0] addr_fixed;
    reg [2:0]  size_fixed;

    always @(*) begin
        case (sel_i)
            4'b0001: begin addr_fixed = {addr_i[31:2], 2'b00}; size_fixed = 3'b000; end
            4'b0010: begin addr_fixed = {addr_i[31:2], 2'b01}; size_fixed = 3'b000; end
            4'b0100: begin addr_fixed = {addr_i[31:2], 2'b10}; size_fixed = 3'b000; end
            4'b1000: begin addr_fixed = {addr_i[31:2], 2'b11}; size_fixed = 3'b000; end
            4'b0011: begin addr_fixed = {addr_i[31:2], 2'b00}; size_fixed = 3'b001; end
            4'b1100: begin addr_fixed = {addr_i[31:2], 2'b10}; size_fixed = 3'b001; end
            4'b1111: begin addr_fixed = {addr_i[31:2], 2'b00}; size_fixed = 3'b010; end
            default: begin addr_fixed = {addr_i[31:2], 2'b00}; size_fixed = 3'b010; end
        endcase
    end

    // ------------------------------------------------------------
    // Endian conversion
    // ------------------------------------------------------------
    wire [31:0] wdata_conv = {data_i[7:0], data_i[15:8], data_i[23:16], data_i[31:24]};
    wire [31:0] rdata_conv = {hrdata[7:0], hrdata[15:8], hrdata[23:16], hrdata[31:24]};

    // ------------------------------------------------------------
    // Control FSM
    // ------------------------------------------------------------
    always @(posedge hclk or negedge rst_n) begin
        if (!rst_n) begin
            state  <= ST_IDLE;
            htrans <= HTRANS_IDLE;
            hsize  <= 3'b000;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
            data_o <= 32'h0;
            ack_o  <= 1'b0;
        end else begin
            ack_o <= 1'b0;
            case (state)
                ST_IDLE: begin
                    htrans <= HTRANS_IDLE;
                    if (cyc_i && stb_i && !ack_o) begin
                        htrans <= HTRANS_NONSEQ;
                        haddr  <= addr_fixed;
                        hsize  <= size_fixed;
                        hwrite <= we_i;
                        state  <= ST_ADDR;
                    end
                end

                ST_ADDR: begin
                    // Hold attributes until slave accepts address phase
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        if (hwrite)
                            hwdata <= wdata_conv;
                        state  <= ST_DATA;
                    end
                end

                ST_DATA: begin
                    htrans <= HTRANS_IDLE;
                    if (hready) begin
                        if (!hwrite)
                            data_o <= rdata_conv;
                        ack_o <= 1'b1;
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state  <= ST_IDLE;
                    htrans <= HTRANS_IDLE;
                end
            endcase

            // Abort if the Wishbone master drops the cycle before address issued
            if (state == ST_ADDR && !cyc_i && !hready) begin
                htrans <= HTRANS_IDLE;
                state  <= ST_IDLE;
            end
        end
    end

endmodule
