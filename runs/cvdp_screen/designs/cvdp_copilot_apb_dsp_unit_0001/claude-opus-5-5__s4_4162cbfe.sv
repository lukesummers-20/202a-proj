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
    localparam ADDR_OPERAND_1    = 10'h000;
    localparam ADDR_OPERAND_2    = 10'h001;
    localparam ADDR_ENABLE       = 10'h002;
    localparam ADDR_WRITE_ADDR   = 10'h003;
    localparam ADDR_WRITE_DATA   = 10'h004;
    localparam ADDR_RESULT       = 10'h005;

    localparam MODE_DISABLED = 8'd0;
    localparam MODE_ADD      = 8'd1;
    localparam MODE_MUL      = 8'd2;
    localparam MODE_WRITE    = 8'd3;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    reg [7:0] r_operand_1;
    reg [7:0] r_operand_2;
    reg [7:0] r_Enable;
    reg [7:0] r_write_address;
    reg [7:0] r_write_data;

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
            mem[r_write_address] <= r_write_data;
    end

    // ------------------------------------------------------------------
    // DSP computation (result available at address 0x5)
    // ------------------------------------------------------------------
    reg [7:0] dsp_result;
    always @(*) begin
        case (r_Enable)
            MODE_ADD: dsp_result = mem[r_operand_1] + mem[r_operand_2];
            MODE_MUL: dsp_result = mem[r_operand_1] * mem[r_operand_2];
            default:  dsp_result = 8'h00;
        endcase
    end

    wire addr_valid = (paddr <= ADDR_RESULT);

    // ------------------------------------------------------------------
    // APB slave logic (no wait states)
    // ------------------------------------------------------------------
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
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
            if (pselx) begin
                pslverr <= ~addr_valid;
                if (pwrite) begin
                    // WRITE_STATE
                    if (penable && addr_valid) begin
                        case (paddr)
                            ADDR_OPERAND_1:  r_operand_1     <= pwdata;
                            ADDR_OPERAND_2:  r_operand_2     <= pwdata;
                            ADDR_ENABLE:     r_Enable        <= pwdata;
                            ADDR_WRITE_ADDR: r_write_address <= pwdata;
                            ADDR_WRITE_DATA: r_write_data    <= pwdata;
                            default: ; // result register is read-only
                        endcase
                    end
                end else begin
                    // READ_STATE
                    case (paddr)
                        ADDR_OPERAND_1:  prdata <= r_operand_1;
                        ADDR_OPERAND_2:  prdata <= r_operand_2;
                        ADDR_ENABLE:     prdata <= r_Enable;
                        ADDR_WRITE_ADDR: prdata <= r_write_address;
                        ADDR_WRITE_DATA: prdata <= r_write_data;
                        ADDR_RESULT:     prdata <= dsp_result;
                        default:         prdata <= 8'h00;
                    endcase
                end
            end else begin
                // IDLE
                pslverr <= 1'b0;
            end
        end
    end

endmodule
