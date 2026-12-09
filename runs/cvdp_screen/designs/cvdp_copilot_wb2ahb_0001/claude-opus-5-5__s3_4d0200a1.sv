module wishbone_to_ahb_bridge (
    // Wishbone ports (from WB master)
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

    // AHB ports (to/from AHB slave)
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

    // HTRANS encodings
    localparam [1:0] HT_IDLE   = 2'b00;
    localparam [1:0] HT_BUSY   = 2'b01;
    localparam [1:0] HT_NONSEQ = 2'b10;
    localparam [1:0] HT_SEQ    = 2'b11;

    // HSIZE encodings
    localparam [2:0] SZ_BYTE  = 3'b000;
    localparam [2:0] SZ_HALF  = 3'b001;
    localparam [2:0] SZ_WORD  = 3'b010;

    // Internal FSM states
    localparam [1:0] ST_IDLE = 2'b00;
    localparam [1:0] ST_ADDR = 2'b01;
    localparam [1:0] ST_DATA = 2'b10;

    reg [1:0] state;

    // Only SINGLE bursts supported
    assign hburst = 3'b000;

    // Combined active-low reset
    wire rst_n = rst_i & hreset_n;

    // ------------------------------------------------------------------
    // Address fixing / size decoding from sel_i
    // ------------------------------------------------------------------
    reg [2:0]  size_c;
    reg [1:0]  alow_c;

    always @(*) begin
        case (sel_i)
            4'b0001: begin size_c = SZ_BYTE; alow_c = 2'b00; end
            4'b0010: begin size_c = SZ_BYTE; alow_c = 2'b01; end
            4'b0100: begin size_c = SZ_BYTE; alow_c = 2'b10; end
            4'b1000: begin size_c = SZ_BYTE; alow_c = 2'b11; end
            4'b0011: begin size_c = SZ_HALF; alow_c = 2'b00; end
            4'b1100: begin size_c = SZ_HALF; alow_c = 2'b10; end
            4'b1111: begin size_c = SZ_WORD; alow_c = 2'b00; end
            default: begin size_c = SZ_WORD; alow_c = 2'b00; end // invalid -> safe word access
        endcase
    end

    wire [31:0] addr_fixed = {addr_i[31:2], alow_c};

    // Endian conversion (byte swap)
    wire [31:0] wdata_swapped = {data_i[7:0], data_i[15:8], data_i[23:16], data_i[31:24]};
    wire [31:0] rdata_swapped = {hrdata[7:0], hrdata[15:8], hrdata[23:16], hrdata[31:24]};

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    always @(posedge hclk or negedge rst_n) begin
        if (!rst_n) begin
            state  <= ST_IDLE;
            htrans <= HT_IDLE;
            hsize  <= SZ_WORD;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
        end else begin
            case (state)
                ST_IDLE: begin
                    if (cyc_i && stb_i) begin
                        htrans <= HT_NONSEQ;
                        hsize  <= size_c;
                        hwrite <= we_i;
                        haddr  <= addr_fixed;
                        state  <= ST_ADDR;
                    end else begin
                        htrans <= HT_IDLE;
                    end
                end
                ST_ADDR: begin
                    // hold address phase until slave accepts it
                    if (hready) begin
                        htrans <= HT_IDLE;
                        if (hwrite)
                            hwdata <= wdata_swapped;
                        state  <= ST_DATA;
                    end
                end
                ST_DATA: begin
                    if (hready) begin
                        htrans <= HT_IDLE;
                        state  <= ST_IDLE;
                    end
                end
                default: begin
                    state  <= ST_IDLE;
                    htrans <= HT_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Wishbone response
    // ------------------------------------------------------------------
    assign ack_o = (state == ST_DATA) && hready && cyc_i && stb_i;

    always @(*) begin
        if ((state == ST_DATA) && hready && !hwrite)
            data_o = rdata_swapped;
        else
            data_o = 32'h0;
    end

endmodule
