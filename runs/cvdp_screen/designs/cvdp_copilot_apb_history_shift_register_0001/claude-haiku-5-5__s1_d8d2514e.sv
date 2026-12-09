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

    // ------------------------------------------------------------------
    // Address map
    // ------------------------------------------------------------------
    localparam [9:0] ADDR_CONTROL = 10'h000;
    localparam [9:0] ADDR_TRAIN   = 10'h001;
    localparam [9:0] ADDR_PREDICT = 10'h002;

    // APB FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] READ_STATE  = 2'd1;
    localparam [1:0] WRITE_STATE = 2'd2;

    // ------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------
    reg  [3:0] control_register;   // [0]=predict_valid [1]=predict_taken
                                   // [2]=train_mispredicted [3]=train_taken
    reg  [6:0] train_history;      // train_history[7] reserved (reads 0)
    reg  [7:0] predict_history;
    reg  [1:0] state;

    // ------------------------------------------------------------------
    // Clock gating
    // Enable latch is transparent while pclk is low, so the gated clock
    // is glitch-free. clk_gate_en asserted -> pclk gated off.
    // ------------------------------------------------------------------
    reg pclk_en_latch;

    always @(negedge pclk or negedge presetn) begin
        if (!presetn)
            pclk_en_latch <= 1'b1;
        else
            pclk_en_latch <= ~clk_gate_en;
    end

    wire gclk     = pclk & pclk_en_latch;
    wire hist_clk = history_shift_valid & pclk_en_latch;

    // ------------------------------------------------------------------
    // Address decode
    // ------------------------------------------------------------------
    wire valid_addr = (paddr == ADDR_CONTROL) ||
                      (paddr == ADDR_TRAIN)   ||
                      (paddr == ADDR_PREDICT);

    // predict_history is read-only over APB; writes to it are errors
    wire bad_access = !valid_addr || (pwrite && (paddr == ADDR_PREDICT));

    // ------------------------------------------------------------------
    // APB CSR logic (gated pclk domain)
    // ------------------------------------------------------------------
    always @(posedge gclk or negedge presetn) begin
        if (!presetn) begin
            state            <= IDLE;
            pready           <= 1'b0;
            prdata           <= 8'h00;
            pslverr          <= 1'b0;
            error_flag       <= 1'b0;
            control_register <= 4'h0;
            train_history    <= 7'h00;
        end else begin
            pready <= 1'b1;

            case (state)
                IDLE: begin
                    if (pselx && !penable) begin
                        if (bad_access) begin
                            pslverr    <= 1'b1;
                            error_flag <= 1'b1;
                        end else begin
                            pslverr    <= 1'b0;
                            error_flag <= 1'b0;
                            state      <= pwrite ? WRITE_STATE : READ_STATE;
                        end
                    end
                end

                READ_STATE: begin
                    case (paddr)
                        ADDR_CONTROL: prdata <= {4'b0000, control_register};
                        ADDR_TRAIN:   prdata <= {1'b0, train_history};
                        ADDR_PREDICT: prdata <= predict_history;
                        default:      prdata <= 8'h00;
                    endcase
                    state <= IDLE;
                end

                WRITE_STATE: begin
                    case (paddr)
                        ADDR_CONTROL: control_register <= pwdata[3:0];
                        ADDR_TRAIN:   train_history    <= pwdata[6:0];
                        default: ;
                    endcase
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Global history shift register (gated history_shift_valid domain)
    // Misprediction has priority over normal prediction update.
    // ------------------------------------------------------------------
    always @(posedge hist_clk or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'h00;
        end else begin
            if (control_register[2]) begin
                // Misprediction recovery: restore pre-branch history and
                // append the actual outcome
                predict_history <= {train_history, control_register[3]};
            end else if (control_register[0]) begin
                // Normal update: shift in predicted direction
                predict_history <= {predict_history[6:0], control_register[1]};
            end
        end
    end

    // ------------------------------------------------------------------
    // Status and interrupts
    // ------------------------------------------------------------------
    assign history_full    = &predict_history;
    assign history_empty   = ~|predict_history;
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
