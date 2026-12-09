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
    // Clock gating: clk_gate_en toggles only on negedge of pclk (pclk low),
    // so an AND-based gate is glitch free.
    // ------------------------------------------------------------------
    wire pclk_gated = pclk & ~clk_gate_en;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    reg [3:0] control_register;   // [0]predict_valid [1]predict_taken [2]train_mispredicted [3]train_taken
    reg [6:0] train_history;
    reg [7:0] predict_history;

    wire predict_valid      = control_register[0];
    wire predict_taken      = control_register[1];
    wire train_mispredicted = control_register[2];
    wire train_taken        = control_register[3];

    // ------------------------------------------------------------------
    // APB interface
    // ------------------------------------------------------------------
    always @(posedge pclk_gated or negedge presetn) begin
        if (!presetn) begin
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'h00;
            control_register <= 4'h0;
            train_history    <= 7'h00;
        end else begin
            pready <= 1'b1;   // no wait states
            if (pselx && penable) begin
                case (paddr)
                    10'h000: begin
                        pslverr <= 1'b0;
                        if (pwrite)
                            control_register <= pwdata[3:0];
                        else
                            prdata <= {4'b0000, control_register};
                    end
                    10'h001: begin
                        pslverr <= 1'b0;
                        if (pwrite)
                            train_history <= pwdata[6:0];
                        else
                            prdata <= {1'b0, train_history};
                    end
                    10'h002: begin
                        pslverr <= 1'b0;
                        if (!pwrite)
                            prdata <= predict_history;
                        // writes to predict_history are ignored
                    end
                    default: begin
                        pslverr <= 1'b1;
                        if (!pwrite)
                            prdata <= 8'h00;
                    end
                endcase
            end else begin
                pslverr <= 1'b0;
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
            if (train_mispredicted)
                predict_history <= {train_history, train_taken};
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
