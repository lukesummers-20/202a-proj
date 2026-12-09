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
    output wire        ack_o,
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

    // AHB sizes
    localparam [2:0] SIZE_BYTE  = 3'b000;
    localparam [2:0] SIZE_HALF  = 3'b001;
    localparam [2:0] SIZE_WORD  = 3'b010;

    // Bridge states
    localparam [1:0] ST_IDLE = 2'b00;
    localparam [1:0] ST_ADDR = 2'b01;
    localparam [1:0] ST_DATA = 2'b10;

    reg [1:0] state;

    // Only SINGLE bursts supported
    assign hburst = 3'b000;

    // ------------------------------------------------------------------
    // Size / address fix derived from sel_i
    // ------------------------------------------------------------------
    reg [2:0] size_c;
    reg [1:0] addr_fix;

    always @(*) begin
        case (sel_i)
            4'b0001: begin size_c = SIZE_BYTE; addr_fix = 2'b00; end
            4'b0010: begin size_c = SIZE_BYTE; addr_fix = 2'b01; end
            4'b0100: begin size_c = SIZE_BYTE; addr_fix = 2'b10; end
            4'b1000: begin size_c = SIZE_BYTE; addr_fix = 2'b11; end
            4'b0011: begin size_c = SIZE_HALF; addr_fix = 2'b00; end
            4'b1100: begin size_c = SIZE_HALF; addr_fix = 2'b10; end
            default: begin size_c = SIZE_WORD; addr_fix = 2'b00; end // word / invalid
        endcase
    end

    // Endian conversion helpers
    wire [31:0] wdata_swapped = {data_i[7:0], data_i[15:8], data_i[23:16], data_i[31:24]};
    wire [31:0] rdata_swapped = {hrdata[7:0], hrdata[15:8], hrdata[23:16], hrdata[31:24]};

    wire rst_active = (!hreset_n) || (!rst_i);

    // ------------------------------------------------------------------
    // Control FSM
    // ------------------------------------------------------------------
    always @(posedge hclk or negedge hreset_n) begin
        if (!hreset_n) begin
            state  <= ST_IDLE;
            htrans <= HTRANS_IDLE;
            hsize  <= SIZE_WORD;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
        end else if (rst_active) begin
            state  <= ST_IDLE;
            htrans <= HTRANS_IDLE;
            hsize  <= SIZE_WORD;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
        end else begin
            case (state)
                ST_IDLE: begin
                    if (cyc_i && stb_i) begin
                        htrans <= HTRANS_NONSEQ;
                        haddr  <= {addr_i[31:2], addr_fix};
                        hsize  <= size_c;
                        hwrite <= we_i;
                        state  <= ST_ADDR;
                    end else begin
                        htrans <= HTRANS_IDLE;
                    end
                end
                ST_ADDR: begin
                    // Hold attributes until address phase accepted
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        hwdata <= wdata_swapped;
                        state  <= ST_DATA;
                    end
                end
                ST_DATA: begin
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        state  <= ST_IDLE;
                    end
                end
                default: begin
                    state  <= ST_IDLE;
                    htrans <= HTRANS_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Wishbone acknowledge and read data
    // ------------------------------------------------------------------
    assign ack_o = (state == ST_DATA) && hready && cyc_i && stb_i && !rst_active;

    always @(*) begin
        if (state == ST_DATA && hready && !hwrite)
            data_o = rdata_swapped;
        else
            data_o = 32'h0;
    end

endmodule
