module ttc_counter_lite (
    input  logic        clk,
    input  logic        reset,
    input  logic [3:0]  axi_addr,
    input  logic [31:0] axi_wdata,
    input  logic        axi_write_en,
    input  logic        axi_read_en,
    output logic [31:0] axi_rdata,
    output logic        interrupt
);

    // Register address map
    localparam logic [3:0] ADDR_COUNT  = 4'h0;
    localparam logic [3:0] ADDR_MATCH  = 4'h1;
    localparam logic [3:0] ADDR_RELOAD = 4'h2;
    localparam logic [3:0] ADDR_CTRL   = 4'h3;
    localparam logic [3:0] ADDR_STATUS = 4'h4;

    // Control register bit positions
    localparam int CTRL_ENABLE_BIT   = 0;
    localparam int CTRL_INTERVAL_BIT = 1;
    localparam int CTRL_INTREN_BIT   = 2;

    // Internal state
    logic [15:0] count_reg;
    logic [15:0] match_value_reg;
    logic [15:0] reload_value_reg;
    logic        enable;
    logic        interval_mode;
    logic        interrupt_enable;
    logic        match_flag;

    // Sequential logic: AXI-Lite writes, counter operation, and reset
    always_ff @(posedge clk) begin
        if (reset) begin
            count_reg        <= 16'd0;
            match_value_reg  <= 16'd0;
            reload_value_reg <= 16'd0;
            enable           <= 1'b0;
            interval_mode    <= 1'b0;
            interrupt_enable <= 1'b0;
            match_flag       <= 1'b0;
        end else begin
            // AXI-Lite register writes
            if (axi_write_en) begin
                case (axi_addr)
                    ADDR_MATCH:  match_value_reg  <= axi_wdata[15:0];
                    ADDR_RELOAD: reload_value_reg <= axi_wdata[15:0];
                    ADDR_CTRL: begin
                        enable           <= axi_wdata[CTRL_ENABLE_BIT];
                        interval_mode    <= axi_wdata[CTRL_INTERVAL_BIT];
                        interrupt_enable <= axi_wdata[CTRL_INTREN_BIT];
                    end
                    ADDR_STATUS: match_flag <= 1'b0; // Write clears interrupt status
                    default: ;
                endcase
            end

            // Counter operation (placed after writes so a match in the same
            // cycle as a status-clear write takes precedence)
            if (enable) begin
                if (count_reg == match_value_reg) begin
                    match_flag <= 1'b1;
                    if (interval_mode)
                        count_reg <= reload_value_reg;
                    // Non-interval mode: hold at match value
                end else begin
                    count_reg <= count_reg + 16'd1;
                end
            end
        end
    end

    // Interrupt generation
    assign interrupt = match_flag & interrupt_enable;

    // AXI-Lite read mux
    always_comb begin
        axi_rdata = 32'd0;
        if (axi_read_en) begin
            case (axi_addr)
                ADDR_COUNT:  axi_rdata = {16'd0, count_reg};
                ADDR_MATCH:  axi_rdata = {16'd0, match_value_reg};
                ADDR_RELOAD: axi_rdata = {16'd0, reload_value_reg};
                ADDR_CTRL:   axi_rdata = {29'd0, interrupt_enable, interval_mode, enable};
                ADDR_STATUS: axi_rdata = {31'd0, match_flag};
                default:     axi_rdata = 32'd0;
            endcase
        end
    end

endmodule
