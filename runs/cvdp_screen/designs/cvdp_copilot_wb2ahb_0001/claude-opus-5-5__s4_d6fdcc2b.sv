module wishbone_to_ahb_bridge (
    // Wishbone side
    input  logic        clk_i,
    input  logic        rst_i,      // active low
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
    input  logic        hreset_n,   // active low
    output logic [1:0]  htrans,
    output logic [2:0]  hsize,
    output logic [2:0]  hburst,
    output logic        hwrite,
    output logic [31:0] haddr,
    output logic [31:0] hwdata,
    input  logic [31:0] hrdata,
    input  logic [1:0]  hresp,
    input  logic        hready
);

    // AHB transfer types
    localparam logic [1:0] HTRANS_IDLE   = 2'b00;
    localparam logic [1:0] HTRANS_BUSY   = 2'b01;
    localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
    localparam logic [1:0] HTRANS_SEQ    = 2'b11;

    localparam logic [2:0] HSIZE_BYTE = 3'b000;
    localparam logic [2:0] HSIZE_HALF = 3'b001;
    localparam logic [2:0] HSIZE_WORD = 3'b010;

    localparam logic [2:0] HBURST_SINGLE = 3'b000;

    typedef enum logic [1:0] {
        ST_IDLE = 2'b00,
        ST_ADDR = 2'b01,
        ST_DATA = 2'b10
    } state_t;

    state_t state;

    // ------------------------------------------------------------------
    // Size / address-fix decode from sel_i
    // ------------------------------------------------------------------
    logic [2:0] size_dec;
    logic [1:0] aoff_dec;

    always_comb begin
        case (sel_i)
            4'b0001: begin size_dec = HSIZE_BYTE; aoff_dec = 2'b00; end
            4'b0010: begin size_dec = HSIZE_BYTE; aoff_dec = 2'b01; end
            4'b0100: begin size_dec = HSIZE_BYTE; aoff_dec = 2'b10; end
            4'b1000: begin size_dec = HSIZE_BYTE; aoff_dec = 2'b11; end
            4'b0011: begin size_dec = HSIZE_HALF; aoff_dec = 2'b00; end
            4'b1100: begin size_dec = HSIZE_HALF; aoff_dec = 2'b10; end
            default: begin size_dec = HSIZE_WORD; aoff_dec = 2'b00; end // 1111 and invalid
        endcase
    end

    // Endian conversion (byte swap)
    function automatic logic [31:0] bswap(input logic [31:0] d);
        bswap = {d[7:0], d[15:8], d[23:16], d[31:24]};
    endfunction

    // ------------------------------------------------------------------
    // Control FSM
    // ------------------------------------------------------------------
    logic [31:0] wdata_hold;

    always_ff @(posedge hclk or negedge hreset_n or negedge rst_i) begin
        if (!hreset_n || !rst_i) begin
            state      <= ST_IDLE;
            htrans     <= HTRANS_IDLE;
            hsize      <= HSIZE_WORD;
            hburst     <= HBURST_SINGLE;
            hwrite     <= 1'b0;
            haddr      <= 32'h0;
            hwdata     <= 32'h0;
            wdata_hold <= 32'h0;
        end else begin
            hburst <= HBURST_SINGLE;
            case (state)
                ST_IDLE: begin
                    htrans <= HTRANS_IDLE;
                    if (cyc_i && stb_i) begin
                        htrans     <= HTRANS_NONSEQ;
                        hsize      <= size_dec;
                        hwrite     <= we_i;
                        haddr      <= {addr_i[31:2], aoff_dec};
                        wdata_hold <= bswap(data_i);
                        state      <= ST_ADDR;
                    end
                end

                ST_ADDR: begin
                    // hold address phase signals until slave accepts
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        hwdata <= wdata_hold;
                        state  <= ST_DATA;
                    end
                end

                ST_DATA: begin
                    htrans <= HTRANS_IDLE;
                    if (hready) begin
                        state <= ST_IDLE;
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
    // Wishbone response
    // ------------------------------------------------------------------
    assign ack_o  = (state == ST_DATA) && hready;
    assign data_o = bswap(hrdata);

endmodule
