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

    // Internal state
    logic [15:0] count_reg;
    logic [15:0] match_value_reg;
    logic [15:0] reload_value_reg;
    logic        enable_reg;
    logic        interval_mode_reg;
    logic        interrupt_enable_reg;
    logic        match_flag;

    // Counter, match detection, and register writes
    always_ff @(posedge clk) begin
        if (reset) begin
            count_reg            <= '0;
            match_value_reg      <= '0;
            reload_value_reg     <= '0;
            enable_reg           <= 1'b0;
            interval_mode_reg    <= 1'b0;
            interrupt_enable_reg <= 1'b0;
            match_flag           <= 1'b0;
        end else begin
            // Counter operation
            if (enable_reg) begin
                if (count_reg == match_value_reg) begin
                    match_flag <= 1'b1;
                    if (interval_mode_reg) begin
                        count_reg <= reload_value_reg;
                    end
                    // Non-interval mode: hold at match value
                end else begin
                    count_reg <= count_reg + 16'd1;
                end
            end

            // AXI-Lite writes
            if (axi_write_en) begin
                case (axi_addr)
                    ADDR_MATCH: begin
                        match_value_reg <= axi_wdata[15:0];
                    end
                    ADDR_RELOAD: begin
                        reload_value_reg <= axi_wdata[15:0];
                    end
                    ADDR_CTRL: begin
                        enable_reg           <= axi_wdata[0];
                        interval_mode_reg    <= axi_wdata[1];
                        interrupt_enable_reg <= axi_wdata[2];
                    end
                    ADDR_STATUS: begin
                        // Writing the status register clears the interrupt
                        match_flag <= 1'b0;
                    end
                    default: ;
                endcase
            end
        end
    end

    // AXI-Lite reads (registered output)
    always_ff @(posedge clk) begin
        if (reset) begin
            axi_rdata <= '0;
        end else if (axi_read_en) begin
            case (axi_addr)
                ADDR_COUNT:  axi_rdata <= {16'd0, count_reg};
                ADDR_MATCH:  axi_rdata <= {16'd0, match_value_reg};
                ADDR_RELOAD: axi_rdata <= {16'd0, reload_value_reg};
                ADDR_CTRL:   axi_rdata <= {29'd0, interrupt_enable_reg, interval_mode_reg, enable_reg};
                ADDR_STATUS: axi_rdata <= {31'd0, match_flag};
                default:     axi_rdata <= '0;
            endcase
        end
    end

    // Interrupt generation
    assign interrupt = match_flag & interrupt_enable_reg;

endmodule
