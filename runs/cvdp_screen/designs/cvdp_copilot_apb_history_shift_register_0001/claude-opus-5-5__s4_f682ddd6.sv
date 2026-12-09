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
    // Clock gating
    input  wire        clk_gate_en,
    // Status & interrupts
    output wire        history_full,
    output wire        history_empty,
    output wire        error_flag,
    output wire        interrupt_full,
    output wire        interrupt_error
);

    //------------------------------------------------------------------
    // Address map
    //------------------------------------------------------------------
    localparam [9:0] ADDR_CTRL    = 10'h000;
    localparam [9:0] ADDR_TRAIN   = 10'h001;
    localparam [9:0] ADDR_PREDICT = 10'h002;

    //------------------------------------------------------------------
    // Clock gating (clk_gate_en changes only on negedge of pclk, so an
    // AND-based gate is glitch free while pclk is high)
    //------------------------------------------------------------------
    wire pclk_gated = pclk & ~clk_gate_en;

    //------------------------------------------------------------------
    // Internal registers
    //------------------------------------------------------------------
    reg [3:0] control_register;   // [7:4] reserved, read as 0
    reg [6:0] train_history;      // [7]   reserved, read as 0
    reg [7:0] predict_history;

    wire predict_valid      = control_register[0];
    wire predict_taken      = control_register[1];
    wire train_mispredicted = control_register[2];
    wire train_taken        = control_register[3];

    wire addr_valid = (paddr == ADDR_CTRL) || (paddr == ADDR_TRAIN) ||
                      (paddr == ADDR_PREDICT);

    //------------------------------------------------------------------
    // Read mux
    //------------------------------------------------------------------
    reg [7:0] rdata_mux;
    always @(*) begin
        case (paddr)
            ADDR_CTRL:    rdata_mux = {4'b0000, control_register};
            ADDR_TRAIN:   rdata_mux = {1'b0, train_history};
            ADDR_PREDICT: rdata_mux = predict_history;
            default:      rdata_mux = 8'h00;
        endcase
    end

    //------------------------------------------------------------------
    // APB slave logic (on gated clock)
    //------------------------------------------------------------------
    always @(posedge pclk_gated or negedge presetn) begin
        if (!presetn) begin
            pready           <= 1'b0;
            pslverr          <= 1'b0;
            prdata           <= 8'h00;
            control_register <= 4'h0;
            train_history    <= 7'h00;
        end else begin
            pready <= 1'b1;   // no wait states
            if (pselx) begin
                pslverr <= ~addr_valid;
                if (pwrite) begin
                    if (penable) begin
                        case (paddr)
                            ADDR_CTRL:  control_register <= pwdata[3:0];
                            ADDR_TRAIN: train_history    <= pwdata[6:0];
                            default: ; // predict_history read-only / invalid
                        endcase
                    end
                end else begin
                    prdata <= rdata_mux;
                end
            end
        end
    end

    //------------------------------------------------------------------
    // Global history shift register
    //------------------------------------------------------------------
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

    //------------------------------------------------------------------
    // Status & interrupts
    //------------------------------------------------------------------
    assign history_full    = (predict_history == 8'hFF);
    assign history_empty   = (predict_history == 8'h00);
    assign error_flag      = pslverr;
    assign interrupt_full  = history_full;
    assign interrupt_error = error_flag;

endmodule
