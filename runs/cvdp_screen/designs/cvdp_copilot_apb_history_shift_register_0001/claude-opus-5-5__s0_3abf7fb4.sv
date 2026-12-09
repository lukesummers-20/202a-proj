module APBGlobalHistoryRegister (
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
    // History shift interface
    input  wire        history_shift_valid,
    // Clock gating enable
    input  wire        clk_gate_en,
    // Status & interrupts
    output wire        history_full,
    output wire        history_empty,
    output wire        error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    // ------------------------------------------------------------------
    // Address map
    // ------------------------------------------------------------------
    localparam [9:0] ADDR_CONTROL  = 10'h000;
    localparam [9:0] ADDR_TRAIN    = 10'h001;
    localparam [9:0] ADDR_PREDICT  = 10'h002;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    reg [3:0] control_register_q;   // bits [7:4] reserved -> read 0
    reg [6:0] train_history_q;      // bit 7 reserved -> read 0
    reg [7:0] predict_history;

    wire [7:0] control_register = {4'b0000, control_register_q};
    wire [7:0] train_history    = {1'b0,    train_history_q};

    wire predict_valid      = control_register_q[0];
    wire predict_taken      = control_register_q[1];
    wire train_mispredicted = control_register_q[2];
    wire train_taken        = control_register_q[3];

    // ------------------------------------------------------------------
    // Clock gating: clk_gate_en toggles only on negedge pclk, so an AND
    // gate is glitch free (pclk low while enable changes).
    // ------------------------------------------------------------------
    wire gated_pclk = pclk & ~clk_gate_en;

    // ------------------------------------------------------------------
    // APB access logic
    // ------------------------------------------------------------------
    wire apb_access = pselx & penable;
    wire addr_valid = (paddr == ADDR_CONTROL) ||
                      (paddr == ADDR_TRAIN)   ||
                      (paddr == ADDR_PREDICT);

    always @(posedge gated_pclk or negedge presetn) begin
        if (!presetn) begin
            pready             <= 1'b0;
            pslverr            <= 1'b0;
            prdata             <= 8'h00;
            control_register_q <= 4'h0;
            train_history_q    <= 7'h00;
        end else begin
            pready <= 1'b1; // no wait states
            if (apb_access) begin
                pslverr <= ~addr_valid;
                if (pwrite) begin
                    // WRITE_STATE
                    case (paddr)
                        ADDR_CONTROL: control_register_q <= pwdata[3:0];
                        ADDR_TRAIN:   train_history_q    <= pwdata[6:0];
                        default: ; // predict_history read-only, others invalid
                    endcase
                end else begin
                    // READ_STATE
                    case (paddr)
                        ADDR_CONTROL: prdata <= control_register;
                        ADDR_TRAIN:   prdata <= train_history;
                        ADDR_PREDICT: prdata <= predict_history;
                        default:      prdata <= 8'h00;
                    endcase
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Global history shift register
    // ------------------------------------------------------------------
    always @(posedge history_shift_valid or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'h00;
        end else begin
            if (train_mispredicted) begin
                predict_history <= {train_history_q, train_taken};
            end else if (predict_valid) begin
                predict_history <= {predict_history[6:0], predict_taken};
            end
        end
    end

    // ------------------------------------------------------------------
    // Status & interrupts
    // ------------------------------------------------------------------
    assign history_full    = (predict_history == 8'hFF);
    assign history_empty   = (predict_history == 8'h00);
    assign error_flag      = pslverr;
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
