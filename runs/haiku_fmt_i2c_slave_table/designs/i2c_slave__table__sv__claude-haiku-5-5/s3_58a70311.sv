module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1;
    logic s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            cnt <= 3'd0;
            q   <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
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
    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACK, S_TX, S_TXACK} state_t;

    state_t state;
    logic sclf;
    logic sdaf;
    logic sclf_d;
    logic sdaf_d;
    logic scl_rise;
    logic scl_fall;
    logic start_ev;
    logic stop_ev;
    logic [2:0] bitcnt;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic [7:0] rxb;
    logic [7:0] rdval;
    logic inaddr;
    logic first;
    logic rd;
    logic ackdrv;

    i2c_glitch_filter u_scl (.clk(clk), .rst(rst), .d(scl),   .q(sclf));
    i2c_glitch_filter u_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sdaf));

    always_ff @(posedge clk) begin
        if (rst) begin
            sclf_d <= 1'b1;
            sdaf_d <= 1'b1;
        end else begin
            sclf_d <= sclf;
            sdaf_d <= sdaf;
        end
    end

    always_comb begin
        scl_rise = sclf & ~sclf_d;
        scl_fall = ~sclf & sclf_d;
        start_ev = sdaf_d & ~sdaf & sclf;
        stop_ev  = ~sdaf_d & sdaf & sclf;
        rxb      = {sh[6:0], sdaf};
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
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
            bitcnt <= 3'd0;
            sh     <= 8'd0;
            txsh   <= 8'd0;
            inaddr <= 1'b0;
            first  <= 1'b0;
            rd     <= 1'b0;
            ackdrv <= 1'b0;
        end else if (start_ev) begin
            state  <= S_RX;
            inaddr <= 1'b1;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
            ackdrv <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until the next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        if (bitcnt != 3'd7) begin
                            sh     <= {sh[6:0], sdaf};
                            bitcnt <= bitcnt + 3'd1;
                        end else begin
                            bitcnt <= 3'd0;
                            if (inaddr) begin
                                inaddr <= 1'b0;
                                if (rxb[7:1] == 7'h3C) begin
                                    rd     <= rxb[0];
                                    first  <= 1'b1;
                                    state  <= S_ACK;
                                    ackdrv <= 1'b0;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                state  <= S_ACK;
                                ackdrv <= 1'b0;
                                if (first) begin
                                    ptr   <= rxb;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0:    reg0_o <= rxb;
                                        8'd1:    reg1_o <= rxb;
                                        8'd2:    reg2_o <= rxb;
                                        8'd3:    reg3_o <= rxb;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                end

                S_ACK: begin
                    if (scl_fall) begin
                        if (!ackdrv) begin
                            sda_o  <= 1'b0;
                            ackdrv <= 1'b1;
                        end else begin
                            ackdrv <= 1'b0;
                            if (rd) begin
                                // first data bit of a read transfer
                                state  <= S_TX;
                                sda_o  <= rdval[7];
                                txsh   <= {rdval[6:0], 1'b0};
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                            end else begin
                                state  <= S_RX;
                                sda_o  <= 1'b1;
                                bitcnt <= 3'd0;
                            end
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end else if (scl_rise) begin
                        if (bitcnt == 3'd7) begin
                            state <= S_TXACK;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                    end else if (scl_rise) begin
                        if (sdaf == 1'b0) begin
                            state  <= S_TX;
                            txsh   <= rdval;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
