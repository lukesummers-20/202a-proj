module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd5) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {M_IGN, M_ADDR, M_WPTR, M_WDATA, M_RDATA} mode_t;

    logic sc, sd, sc_d, sd_d;
    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(sc));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sd));

    mode_t       mode;
    logic [3:0]  cnt;
    logic        ackph, first, mack;
    logic [7:0]  shreg, txb, ptr;
    logic [7:0]  rdval;

    logic rise, fall, start, stop;
    always_comb begin
        rise  = sc & ~sc_d;
        fall  = ~sc & sc_d;
        start = sc & sd_d & ~sd;
        stop  = sc & ~sd_d & sd;
    end

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sc_d   <= 1'b1;
            sd_d   <= 1'b1;
            mode   <= M_IGN;
            cnt    <= 4'd0;
            ackph  <= 1'b0;
            first  <= 1'b0;
            mack   <= 1'b0;
            shreg  <= 8'h00;
            txb    <= 8'h00;
            ptr    <= 8'h00;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            sc_d <= sc;
            sd_d <= sd;
            if (start) begin
                mode  <= M_ADDR;
                cnt   <= 4'd0;
                ackph <= 1'b0;
                first <= 1'b0;
                sda_o <= 1'b1;
            end else if (stop) begin
                mode  <= M_IGN;
                cnt   <= 4'd0;
                ackph <= 1'b0;
                first <= 1'b0;
                sda_o <= 1'b1;
            end else if (rise) begin
                if (mode != M_IGN) begin
                    if (ackph) begin
                        if (mode == M_RDATA && !first) mack <= ~sd;
                    end else if (cnt < 4'd8) begin
                        cnt   <= cnt + 4'd1;
                        shreg <= {shreg[6:0], sd};
                    end
                end
            end else if (fall) begin
                if (mode != M_IGN) begin
                    if (ackph) begin
                        ackph <= 1'b0;
                        cnt   <= 4'd0;
                        first <= 1'b0;
                        if (mode == M_RDATA) begin
                            if (first || mack) begin
                                txb   <= rdval;
                                sda_o <= rdval[7];
                            end else begin
                                mode  <= M_IGN;
                                sda_o <= 1'b1;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end else if (cnt == 4'd8) begin
                        ackph <= 1'b1;
                        case (mode)
                            M_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    if (shreg[0]) begin
                                        mode  <= M_RDATA;
                                        first <= 1'b1;
                                    end else begin
                                        mode <= M_WPTR;
                                    end
                                end else begin
                                    mode  <= M_IGN;
                                    sda_o <= 1'b1;
                                end
                            end
                            M_WPTR: begin
                                ptr   <= shreg;
                                sda_o <= 1'b0;
                                mode  <= M_WDATA;
                            end
                            M_WDATA: begin
                                sda_o <= 1'b0;
                                ptr   <= ptr + 8'd1;
                                case (ptr)
                                    8'd0:    reg0_o <= shreg;
                                    8'd1:    reg1_o <= shreg;
                                    8'd2:    reg2_o <= shreg;
                                    8'd3:    reg3_o <= shreg;
                                    default: ;
                                endcase
                            end
                            M_RDATA: begin
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b1;
                            end
                            default: ;
                        endcase
                    end else if (mode == M_RDATA && cnt != 4'd0) begin
                        sda_o <= txb[~cnt[2:0]];
                    end
                end
            end
        end
    end

endmodule
