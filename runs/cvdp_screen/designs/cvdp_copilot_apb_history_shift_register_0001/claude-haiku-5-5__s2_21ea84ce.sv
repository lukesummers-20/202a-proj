module APBGlobalHistoryRegister (
    // Clock & reset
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
    output reg         error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    // Internal state
    reg [7:0] control_register;   // 0x0
    reg [6:0] train_history;      // 0x1
    reg [7:0] predict_history;    // 0x2 (read-only via APB)

    // Clock gating: latch enable on negative edge of pclk (transparent while pclk low)
    reg gate_q;
    always @(*) begin
        if (!pclk)
            gate_q = ~clk_gate_en;
    end

    // Gated clocks
    wire pclk_g = pclk & gate_q;                 // gated APB clock
    wire hist_clk = history_shift_valid & gate_q; // gated history shift event clock

    // APB decode
    wire access     = pselx & penable;
    wire valid_addr = (paddr == 10'h000) || (paddr == 10'h001) || (paddr == 10'h002);

    // APB register access (pclk domain)
    always @(posedge pclk_g or negedge presetn) begin
        if (!presetn) begin
            pready           <= 1'b0;
            prdata           <= 8'b0;
            pslverr          <= 1'b0;
            control_register <= 8'b0;
            train_history    <= 7'b0;
            error_flag       <= 1'b0;
        end else begin
            pready <= 1'b1;
            if (access) begin
                if (!valid_addr) begin
                    pslverr    <= 1'b1;
                    error_flag <= 1'b1;
                end else begin
                    pslverr <= 1'b0;
                    if (pwrite) begin
                        case (paddr)
                            10'h000: control_register <= {4'b0, pwdata[3:0]};
                            10'h001: train_history    <= pwdata[6:0];
                            default: ;  // 0x2 is read-only; write ignored
                        endcase
                    end else begin
                        case (paddr)
                            10'h000: prdata <= {4'b0, control_register[3:0]};
                            10'h001: prdata <= {1'b0, train_history};
                            10'h002: prdata <= predict_history;
                            default: prdata <= 8'b0;
                        endcase
                    end
                end
            end else begin
                pslverr <= 1'b0;
            end
        end
    end

    // Predict history shift register (updated on gated history_shift_valid edge)
    // Misprediction has highest priority.
    always @(posedge hist_clk or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'b0;
        end else if (control_register[2]) begin
            // Misprediction: restore pre-branch history and insert actual outcome
            predict_history <= {train_history, control_register[3]};
        end else if (control_register[0]) begin
            // Normal prediction: shift in predicted direction at LSB
            predict_history <= {predict_history[6:0], control_register[1]};
        end
    end

    // Status and interrupts
    assign history_full    = (predict_history == 8'hFF);
    assign history_empty   = (predict_history == 8'h00);
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
