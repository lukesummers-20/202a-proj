module APBGlobalHistoryRegister (
    // Clock and reset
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
    input  wire        clk_gate_en,

    // Status and interrupts
    output wire        history_full,
    output wire        history_empty,
    output reg         error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    // Register addresses
    localparam [9:0] ADDR_CONTROL = 10'h000;
    localparam [9:0] ADDR_TRAIN   = 10'h001;
    localparam [9:0] ADDR_PREDICT = 10'h002;

    // APB FSM states
    localparam [1:0] ST_IDLE  = 2'd0;
    localparam [1:0] ST_READ  = 2'd1;
    localparam [1:0] ST_WRITE = 2'd2;

    reg [3:0]  control_register;   // [0]=predict_valid, [1]=predict_taken,
                                   // [2]=train_mispredicted, [3]=train_taken
    reg [6:0]  train_history;
    reg [7:0]  predict_history;
    reg [1:0]  state;

    // ------------------------------------------------------------------
    // Clock gating: enable latched on the negative edge of pclk so that
    // the gated clock cannot glitch while pclk is high.
    // ------------------------------------------------------------------
    reg clk_en_latch;

    always @(negedge pclk or negedge presetn) begin
        if (!presetn)
            clk_en_latch <= 1'b1;
        else
            clk_en_latch <= ~clk_gate_en;
    end

    wire gated_shift_clk = history_shift_valid & clk_en_latch;

    // ------------------------------------------------------------------
    // Global history shift register (gated clock domain)
    // Misprediction has highest priority over normal prediction shift.
    // ------------------------------------------------------------------
    always @(posedge gated_shift_clk or negedge presetn) begin
        if (!presetn) begin
            predict_history <= 8'b0;
        end else if (control_register[2]) begin
            // Misprediction recovery: restore pre-branch history and
            // insert actual outcome of the mispredicted branch.
            predict_history <= {train_history[6:0], control_register[3]};
        end else if (control_register[0]) begin
            // Normal update: shift in predicted direction.
            predict_history <= {predict_history[6:0], control_register[1]};
        end
    end

    // ------------------------------------------------------------------
    // APB interface (pclk domain)
    // ------------------------------------------------------------------
    reg err_next;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'b0;
            control_register <= 4'b0;
            train_history    <= 7'b0;
            state            <= ST_IDLE;
            error_flag       <= 1'b0;
        end else begin
            pready  <= 1'b1;
            pslverr <= 1'b0;
            err_next = 1'b0;

            case (state)
                ST_IDLE: begin
                    prdata <= 8'b0;
                    if (pselx) begin
                        if (pwrite)
                            state <= ST_WRITE;
                        else
                            state <= ST_READ;
                    end
                end

                ST_READ: begin
                    state <= ST_IDLE;
                    case (paddr)
                        ADDR_CONTROL: prdata <= {4'b0, control_register};
                        ADDR_TRAIN:   prdata <= {1'b0, train_history};
                        ADDR_PREDICT: prdata <= predict_history;
                        default: begin
                            prdata   <= 8'b0;
                            err_next = 1'b1;
                        end
                    endcase
                    pslverr    <= err_next;
                    error_flag <= err_next;
                end

                ST_WRITE: begin
                    state <= ST_IDLE;
                    case (paddr)
                        ADDR_CONTROL: control_register <= pwdata[3:0];
                        ADDR_TRAIN:   train_history    <= pwdata[6:0];
                        ADDR_PREDICT: err_next = 1'b1;   // read-only register
                        default:      err_next = 1'b1;
                    endcase
                    pslverr    <= err_next;
                    error_flag <= err_next;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Status and interrupt outputs
    // ------------------------------------------------------------------
    assign history_full    = &predict_history;
    assign history_empty   = ~|predict_history;
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
