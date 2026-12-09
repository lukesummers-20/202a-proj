module APBGlobalHistoryRegister (
    input  wire        pclk,
    input  wire        presetn,

    input  wire [9:0]  paddr,
    input  wire        pselx,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  pwdata,
    output reg         pready,
    output reg  [7:0]  prdata,
    output reg         pslverr,

    input  wire        history_shift_valid,

    input  wire        clk_gate_en,

    output wire        history_full,
    output wire        history_empty,
    output reg         error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    // ------------------------------------------------------------------
    // Address map
    // ------------------------------------------------------------------
    localparam [9:0] ADDR_CONTROL = 10'h000;
    localparam [9:0] ADDR_TRAIN   = 10'h001;
    localparam [9:0] ADDR_PREDICT = 10'h002;

    // APB FSM states
    localparam [1:0] S_IDLE  = 2'd0;
    localparam [1:0] S_READ  = 2'd1;
    localparam [1:0] S_WRITE = 2'd2;

    // ------------------------------------------------------------------
    // Clock gating (latch-based, glitch-free)
    // clk_gate_en is sampled while pclk is low; when latched high the
    // pclk is blocked for the following high phase.
    // ------------------------------------------------------------------
    reg gate_latch;

    always @(pclk or clk_gate_en or presetn) begin
        if (!presetn)
            gate_latch <= 1'b0;
        else if (!pclk)
            gate_latch <= clk_gate_en;
    end

    wire gclk = pclk & ~gate_latch;

    // ------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------
    reg [7:0] control_register;   // [0] predict_valid, [1] predict_taken,
                                  // [2] train_mispredicted, [3] train_taken
    reg [6:0] train_history;      // train_history[6:0]
    reg [7:0] predict_history;    // global history shift register
    reg [1:0] state;

    wire predict_valid        = control_register[0];
    wire predict_taken        = control_register[1];
    wire train_mispredicted   = control_register[2];
    wire train_taken          = control_register[3];

    // ------------------------------------------------------------------
    // APB FSM and CSR access (gated pclk domain)
    // ------------------------------------------------------------------
    always @(posedge gclk or negedge presetn) begin
        if (!presetn) begin
            state            <= S_IDLE;
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'h00;
            control_register <= 8'h00;
            train_history    <= 7'h00;
            error_flag       <= 1'b0;
        end else begin
            pready <= 1'b1;   // no wait states supported

            case (state)
                S_IDLE: begin
                    pslverr <= 1'b0;
                    if (pselx && !penable) begin
                        state <= pwrite ? S_WRITE : S_READ;
                    end
                end

                S_READ: begin
                    case (paddr)
                        ADDR_CONTROL: begin
                            prdata     <= {4'b0000, control_register[3:0]};
                            pslverr    <= 1'b0;
                            error_flag <= 1'b0;
                        end
                        ADDR_TRAIN: begin
                            prdata     <= {1'b0, train_history};
                            pslverr    <= 1'b0;
                            error_flag <= 1'b0;
                        end
                        ADDR_PREDICT: begin
                            prdata     <= predict_history;
                            pslverr    <= 1'b0;
                            error_flag <= 1'b0;
                        end
                        default: begin
                            prdata     <= 8'h00;
                            pslverr    <= 1'b1;
                            error_flag <= 1'b1;
                        end
                    endcase
                    state <= S_IDLE;
                end

                S_WRITE: begin
                    case (paddr)
                        ADDR_CONTROL: begin
                            control_register <= {4'b0000, pwdata[3:0]};
                            pslverr          <= 1'b0;
                            error_flag       <= 1'b0;
                        end
                        ADDR_TRAIN: begin
                            train_history <= pwdata[6:0];
                            pslverr       <= 1'b0;
                            error_flag    <= 1'b0;
                        end
                        ADDR_PREDICT: begin
                            // predict_history is read-only over APB
                            pslverr    <= 1'b1;
                            error_flag <= 1'b1;
                        end
                        default: begin
                            pslverr    <= 1'b1;
                            error_flag <= 1'b1;
                        end
                    endcase
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // History shift register (updated on rising edge of history_shift_valid)
    // Misprediction has highest priority.
    // ------------------------------------------------------------------
    always @(posedge history_shift_valid or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'h00;
        end else if (train_mispredicted) begin
            predict_history <= {train_history, train_taken};
        end else if (predict_valid) begin
            predict_history <= {predict_history[6:0], predict_taken};
        end
    end

    // ------------------------------------------------------------------
    // Status and interrupts
    // ------------------------------------------------------------------
    assign history_full    = (predict_history == 8'hFF);
    assign history_empty   = (predict_history == 8'h00);
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
