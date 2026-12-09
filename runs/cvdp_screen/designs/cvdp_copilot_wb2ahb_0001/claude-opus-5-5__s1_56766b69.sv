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

    // HTRANS encodings
    localparam [1:0] HT_IDLE   = 2'b00;
    localparam [1:0] HT_BUSY   = 2'b01;
    localparam [1:0] HT_NONSEQ = 2'b10;
    localparam [1:0] HT_SEQ    = 2'b11;

    // Bridge states
    localparam [1:0] S_IDLE = 2'b00;
    localparam [1:0] S_ADDR = 2'b01;
    localparam [1:0] S_DATA = 2'b10;

    reg [1:0] state;

    assign hburst = 3'b000; // SINGLE only

    // ------------------------------------------------------------------
    // Address fixing / size decode from sel_i
    // ------------------------------------------------------------------
    reg [31:0] addr_fixed;
    reg [2:0]  size_d;

    always @(*) begin
        case (sel_i)
            4'b0001: begin addr_fixed = {addr_i[31:2], 2'b00}; size_d = 3'b000; end
            4'b0010: begin addr_fixed = {addr_i[31:2], 2'b01}; size_d = 3'b000; end
            4'b0100: begin addr_fixed = {addr_i[31:2], 2'b10}; size_d = 3'b000; end
            4'b1000: begin addr_fixed = {addr_i[31:2], 2'b11}; size_d = 3'b000; end
            4'b0011: begin addr_fixed = {addr_i[31:2], 2'b00}; size_d = 3'b001; end
            4'b1100: begin addr_fixed = {addr_i[31:2], 2'b10}; size_d = 3'b001; end
            4'b1111: begin addr_fixed = {addr_i[31:2], 2'b00}; size_d = 3'b010; end
            default: begin addr_fixed = {addr_i[31:2], 2'b00}; size_d = 3'b010; end
        endcase
    end

    // ------------------------------------------------------------------
    // Endian conversion
    // ------------------------------------------------------------------
    wire [31:0] wdata_conv = {data_i[7:0], data_i[15:8], data_i[23:16], data_i[31:24]};
    wire [31:0] rdata_conv = {hrdata[7:0], hrdata[15:8], hrdata[23:16], hrdata[31:24]};

    always @(*) begin
        data_o = rdata_conv;
    end

    // ------------------------------------------------------------------
    // Acknowledge: end of AHB data phase
    // ------------------------------------------------------------------
    assign ack_o = (state == S_DATA) && hready && cyc_i && stb_i;

    // ------------------------------------------------------------------
    // Control FSM
    // ------------------------------------------------------------------
    always @(posedge hclk or negedge hreset_n) begin
        if (!hreset_n) begin
            state  <= S_IDLE;
            htrans <= HT_IDLE;
            hsize  <= 3'b000;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
        end else if (!rst_i) begin
            state  <= S_IDLE;
            htrans <= HT_IDLE;
            hsize  <= 3'b000;
            hwrite <= 1'b0;
            haddr  <= 32'h0;
            hwdata <= 32'h0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (cyc_i && stb_i) begin
                        htrans <= HT_NONSEQ;
                        haddr  <= addr_fixed;
                        hsize  <= size_d;
                        hwrite <= we_i;
                        hwdata <= wdata_conv;
                        state  <= S_ADDR;
                    end else begin
                        htrans <= HT_IDLE;
                    end
                end
                S_ADDR: begin
                    if (hready) begin
                        // address phase accepted; move to data phase
                        htrans <= HT_IDLE;
                        state  <= S_DATA;
                    end
                    // else hold all attributes
                end
                S_DATA: begin
                    if (hready) begin
                        htrans <= HT_IDLE;
                        state  <= S_IDLE;
                    end
                end
                default: begin
                    htrans <= HT_IDLE;
                    state  <= S_IDLE;
                end
            endcase
        end
    end

endmodule
