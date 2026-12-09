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

    // Synchronizer + glitch filter: output follows input only after the
    // input has differed for 5 consecutive clk samples.
    // (defined below as i2c_slave_filt)
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_slave_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_slave_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    typedef enum logic [2:0] {
        M_IGNORE = 3'd0,
        M_ADDR   = 3'd1,
        M_WPTR   = 3'd2,
        M_WDATA  = 3'd3,
        M_READ   = 3'd4
    } mode_t;

    mode_t       mode;
    logic [3:0]  bitcnt;
    logic [7:0]  shreg;
    logic [7:0]  txb;
    logic [7:0]  ptr;

    logic ev_start, ev_stop, ev_rise, ev_fall;
    assign ev_start = scl_f & sda_p & ~sda_f;
    assign ev_stop  = scl_f & ~sda_p & sda_f;
    assign ev_rise  = scl_f & ~scl_p;
    assign ev_fall  = ~scl_f & scl_p;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            sda_o  <= 1'b1;
            mode   <= M_IGNORE;
            bitcnt <= 4'd0;
            shreg  <= 8'h00;
            txb    <= 8'h00;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (ev_start) begin
                mode   <= M_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (ev_stop) begin
                mode   <= M_IGNORE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (ev_rise) begin
                if (bitcnt < 4'd8) begin
                    bitcnt <= bitcnt + 4'd1;
                    if (mode == M_ADDR || mode == M_WPTR || mode == M_WDATA)
                        shreg <= {shreg[6:0], sda_f};
                end else if (bitcnt == 4'd8) begin
                    bitcnt <= 4'd9;
                    if (mode == M_READ && sda_f)
                        mode <= M_IGNORE;   // master did not acknowledge
                end
            end else if (ev_fall) begin
                if (bitcnt == 4'd8) begin
                    // end of 8th pulse
                    case (mode)
                        M_ADDR: begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                mode  <= shreg[0] ? M_READ : M_WPTR;
                            end else begin
                                sda_o <= 1'b1;
                                mode  <= M_IGNORE;
                            end
                        end
                        M_WPTR: begin
                            ptr   <= shreg;
                            sda_o <= 1'b0;
                            mode  <= M_WDATA;
                        end
                        M_WDATA: begin
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end
                        M_READ: begin
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b1;
                        end
                        default: sda_o <= 1'b1;
                    endcase
                end else if (bitcnt == 4'd9) begin
                    // end of acknowledge pulse
                    bitcnt <= 4'd0;
                    if (mode == M_READ) begin
                        txb   <= rd_val;
                        sda_o <= rd_val[7];
                    end else begin
                        sda_o <= 1'b1;
                    end
                end else if (bitcnt != 4'd0) begin
                    if (mode == M_READ)
                        sda_o <= txb[3'd7 - bitcnt[2:0]];
                    else
                        sda_o <= 1'b1;
                end
            end
        end
    end

endmodule

module i2c_slave_filt (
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
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
        end
    end
endmodule
