module apb_dsp_unit (
    // Clock & Reset
    input  wire        pclk,
    input  wire        presetn,
    // APB interface
    input  wire [9:0]  paddr,
    input  wire        pselx,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  pwdata,
    output reg         pready,
    output reg  [7:0]  prdata,
    output reg         pslverr,
    // SRAM interface
    input  wire        sram_valid
);

    // ------------------------------------------------------------------
    // Register address map
    // ------------------------------------------------------------------
    localparam [9:0] ADDR_OPERAND_1    = 10'h000;
    localparam [9:0] ADDR_OPERAND_2    = 10'h001;
    localparam [9:0] ADDR_ENABLE       = 10'h002;
    localparam [9:0] ADDR_WRITE_ADDR   = 10'h003;
    localparam [9:0] ADDR_WRITE_DATA   = 10'h004;
    localparam [9:0] ADDR_RESULT       = 10'h005;

    // Modes
    localparam [7:0] MODE_DISABLED = 8'd0;
    localparam [7:0] MODE_ADD      = 8'd1;
    localparam [7:0] MODE_MUL      = 8'd2;
    localparam [7:0] MODE_WRITE    = 8'd3;

    // FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] WRITE_STATE = 2'd1;
    localparam [1:0] READ_STATE  = 2'd2;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    reg [7:0] r_operand_1;
    reg [7:0] r_operand_2;
    reg [7:0] r_Enable;
    reg [7:0] r_write_address;
    reg [7:0] r_write_data;
    reg [7:0] r_result;

    reg [1:0] state;

    // 1 KB SRAM
    reg [7:0] mem [0:1023];

    integer i;
    initial begin
        for (i = 0; i < 1024; i = i + 1)
            mem[i] = 8'h00;
    end

    // ------------------------------------------------------------------
    // SRAM write: on rising edge of sram_valid in write mode
    // ------------------------------------------------------------------
    always @(posedge sram_valid) begin
        if (r_Enable == MODE_WRITE)
            mem[{2'b00, r_write_address}] <= r_write_data;
    end

    // ------------------------------------------------------------------
    // DSP computation
    // ------------------------------------------------------------------
    wire [7:0] op_a = mem[{2'b00, r_operand_1}];
    wire [7:0] op_b = mem[{2'b00, r_operand_2}];
    wire [7:0] sum_w  = op_a + op_b;
    wire [7:0] prod_w = op_a * op_b;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            r_result <= 8'h00;
        end else begin
            case (r_Enable)
                MODE_ADD: r_result <= sum_w;
                MODE_MUL: r_result <= prod_w;
                default:  r_result <= r_result;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Read mux
    // ------------------------------------------------------------------
    reg [7:0] rd_mux;
    always @(*) begin
        case (paddr)
            ADDR_OPERAND_1:  rd_mux = r_operand_1;
            ADDR_OPERAND_2:  rd_mux = r_operand_2;
            ADDR_ENABLE:     rd_mux = r_Enable;
            ADDR_WRITE_ADDR: rd_mux = r_write_address;
            ADDR_WRITE_DATA: rd_mux = r_write_data;
            ADDR_RESULT:     rd_mux = (r_Enable == MODE_ADD) ? sum_w :
                                      (r_Enable == MODE_MUL) ? prod_w : r_result;
            default:         rd_mux = 8'h00;
        endcase
    end

    wire addr_valid = (paddr <= ADDR_RESULT);

    // ------------------------------------------------------------------
    // APB FSM
    // ------------------------------------------------------------------
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            pslverr         <= 1'b0;
            prdata          <= 8'h00;
            r_operand_1     <= 8'h00;
            r_operand_2     <= 8'h00;
            r_Enable        <= 8'h00;
            r_write_address <= 8'h00;
            r_write_data    <= 8'h00;
        end else begin
            pready <= 1'b1;
            case (state)
                IDLE: begin
                    if (pselx && !penable) begin
                        pslverr <= ~addr_valid;
                        if (pwrite) begin
                            state <= WRITE_STATE;
                        end else begin
                            state  <= READ_STATE;
                            prdata <= addr_valid ? rd_mux : 8'h00;
                        end
                    end else begin
                        pslverr <= 1'b0;
                    end
                end

                WRITE_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= ~addr_valid;
                        case (paddr)
                            ADDR_OPERAND_1:  r_operand_1     <= pwdata;
                            ADDR_OPERAND_2:  r_operand_2     <= pwdata;
                            ADDR_ENABLE:     r_Enable        <= pwdata;
                            ADDR_WRITE_ADDR: r_write_address <= pwdata;
                            ADDR_WRITE_DATA: r_write_data    <= pwdata;
                            default: ; // 0x5 is read-only result; others invalid
                        endcase
                    end
                    state <= IDLE;
                end

                READ_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= ~addr_valid;
                        prdata  <= addr_valid ? rd_mux : 8'h00;
                    end
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
