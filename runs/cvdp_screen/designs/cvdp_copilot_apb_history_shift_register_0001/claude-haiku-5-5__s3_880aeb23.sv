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

    // Clock gating enable (sampled while pclk is low)
    input  wire        clk_gate_en,

    // Status & interrupts
    output wire        history_full,
    output wire        history_empty,
    output reg         error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    // Address map
    localparam [9:0] ADDR_CONTROL = 10'h000;
    localparam [9:0] ADDR_TRAIN   = 10'h001;
    localparam [9:0] ADDR_PREDICT = 10'h002;

    // APB FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] READ_STATE  = 2'd1;
    localparam [1:0] WRITE_STATE = 2'd2;

    reg  [1:0] state;

    // CSR storage
    reg  [3:0] control_register;   // [0]=predict_valid [1]=predict_taken [2]=train_mispredicted [3]=train_taken
    reg  [6:0] train_history;
    reg  [7:0] predict_history;

    // Clock gating: latch clk_gate_en while pclk is low to avoid glitches
    reg        en_latch;
    always @(*) begin
        if (!presetn)
            en_latch = 1'b1;
        else if (!pclk)
            en_latch = ~clk_gate_en;
    end

    wire gated_pclk = pclk & en_latch;
    wire hist_gclk  = history_shift_valid & en_latch;

    // Status / interrupt outputs
    assign history_full    = (predict_history == 8'hFF);
    assign history_empty   = (predict_history == 8'h00);
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

    // APB control path (gated pclk domain)
    always @(posedge gated_pclk or negedge presetn) begin
        if (!presetn) begin
            state            <= IDLE;
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'h00;
            control_register <= 4'h0;
            train_history    <= 7'h00;
            error_flag       <= 1'b0;
        end else begin
            pready <= 1'b1;
            case (state)
                IDLE: begin
                    pslverr <= 1'b0;
                    if (pselx && !penable)
                        state <= pwrite ? WRITE_STATE : READ_STATE;
                end

                READ_STATE: begin
                    state <= IDLE;
                    case (paddr)
                        ADDR_CONTROL: prdata <= {4'b0000, control_register};
                        ADDR_TRAIN:   prdata <= {1'b0, train_history};
                        ADDR_PREDICT: prdata <= predict_history;
                        default:      prdata <= 8'h00;
                    endcase
                    pslverr    <= !((paddr == ADDR_CONTROL) || (paddr == ADDR_TRAIN) || (paddr == ADDR_PREDICT));
                    error_flag <= !((paddr == ADDR_CONTROL) || (paddr == ADDR_TRAIN) || (paddr == ADDR_PREDICT));
                end

                WRITE_STATE: begin
                    state <= IDLE;
                    // predict_history is read-only over APB; writes to it and
                    // to unknown addresses are flagged as errors.
                    if (paddr == ADDR_CONTROL) begin
                        control_register <= pwdata[3:0];
                        pslverr    <= 1'b0;
                        error_flag <= 1'b0;
                    end else if (paddr == ADDR_TRAIN) begin
                        train_history <= pwdata[6:0];
                        pslverr    <= 1'b0;
                        error_flag <= 1'b0;
                    end else begin
                        pslverr    <= 1'b1;
                        error_flag <= 1'b1;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    // Predict history shift register (history_shift_valid gated domain)
    // Misprediction has highest priority: restore history and insert actual outcome.
    always @(posedge hist_gclk or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'h00;
        end else if (control_register[2]) begin
            predict_history <= {train_history[6:0], control_register[3]};
        end else if (control_register[0]) begin
            predict_history <= {predict_history[6:0], control_register[1]};
        end
    end

endmodule
