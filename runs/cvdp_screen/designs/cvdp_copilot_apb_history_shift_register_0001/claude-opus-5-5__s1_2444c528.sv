module APBGlobalHistoryRegister (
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
    // Clock gating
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
    reg [7:0] control_register;
    reg [7:0] train_history;
    reg [7:0] predict_history;

    // Control fields
    wire predict_valid      = control_register[0];
    wire predict_taken      = control_register[1];
    wire train_mispredicted = control_register[2];
    wire train_taken        = control_register[3];

    // ------------------------------------------------------------------
    // Clock gating: clk_gate_en changes only on negedge of pclk,
    // so a simple AND gate is glitch-free.
    // ------------------------------------------------------------------
    wire pclk_gated = pclk & ~clk_gate_en;

    // ------------------------------------------------------------------
    // Address decode
    // ------------------------------------------------------------------
    wire addr_valid = (paddr == ADDR_CONTROL) ||
                      (paddr == ADDR_TRAIN)   ||
                      (paddr == ADDR_PREDICT);

    // ------------------------------------------------------------------
    // APB interface logic
    // ------------------------------------------------------------------
    always @(posedge pclk_gated or negedge presetn) begin
        if (!presetn) begin
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'h00;
            control_register <= 8'h00;
            train_history    <= 8'h00;
        end else begin
            pready <= 1'b1;
            if (pselx) begin
                pslverr <= ~addr_valid;
                if (!pwrite) begin
                    // READ
                    case (paddr)
                        ADDR_CONTROL: prdata <= {4'b0000, control_register[3:0]};
                        ADDR_TRAIN:   prdata <= {1'b0, train_history[6:0]};
                        ADDR_PREDICT: prdata <= predict_history;
                        default:      prdata <= 8'h00;
                    endcase
                end else if (penable) begin
                    // WRITE (access phase)
                    case (paddr)
                        ADDR_CONTROL: control_register <= {4'b0000, pwdata[3:0]};
                        ADDR_TRAIN:   train_history    <= {1'b0, pwdata[6:0]};
                        default: ; // predict_history is read-only; invalid -> pslverr
                    endcase
                end
            end else begin
                pslverr <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------
    // History shift register update
    // ------------------------------------------------------------------
    always @(posedge history_shift_valid or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'h00;
        end else begin
            if (train_mispredicted)
                predict_history <= {train_history[6:0], train_taken};
            else if (predict_valid)
                predict_history <= {predict_history[6:0], predict_taken};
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
