module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic raw,
    output logic stable
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        s1 <= raw;
        s2 <= s1;
        if (rst) begin
            stable <= 1'b1;
            cnt    <= 3'd0;
        end else if (s2 == stable) begin
            cnt <= 3'd0;
        end else if (cnt == 3'd4) begin
            stable <= s2;
            cnt    <= 3'd0;
        end else begin
            cnt <= cnt + 3'd1;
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

    typedef enum logic [3:0] {
        S_IDLE,    // not addressed / waiting for START
        S_ADDR,    // receiving address byte
        S_AKA_P,   // address ack: drive low phase
        S_AKA_H,   // address ack: high phase
        S_RX,      // receiving write data byte
        S_AKD_P,   // data ack: drive low phase
        S_AKD_H,   // data ack: high phase
        S_TX,      // transmitting read data bits
        S_TXACK,   // release after last bit, sample master ack
        S_TXLD     // load next byte to transmit
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    logic start, stop;

    logic [2:0] bitcnt;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       rd;
    logic       first;
    logic [7:0] rdata;
    logic [7:0] regf [0:3];

    i2c_glitch_filter u_scl_filt (
        .clk(clk), .rst(rst), .raw(scl), .stable(scl_f)
    );
    i2c_glitch_filter u_sda_filt (
        .clk(clk), .rst(rst), .raw(sda_i), .stable(sda_f)
    );

    always_comb begin
        scl_rise = scl_f && !scl_q;
        scl_fall = !scl_f && scl_q;
        sda_rise = sda_f && !sda_q;
        sda_fall = !sda_f && sda_q;
        start    = sda_fall && scl_f;
        stop     = sda_rise && scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rdata = regf[0];
            8'd1:    rdata = regf[1];
            8'd2:    rdata = regf[2];
            8'd3:    rdata = regf[3];
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    assign reg0_o = regf[0];
    assign reg1_o = regf[1];
    assign reg2_o = regf[2];
    assign reg3_o = regf[3];

    always_ff @(posedge clk) begin
        scl_q <= scl_f;
        sda_q <= sda_f;

        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 3'd0;
            sh     <= 8'd0;
            txsh   <= 8'd0;
            ptr    <= 8'd0;
            rd     <= 1'b0;
            first  <= 1'b1;
            regf[0] <= 8'd0;
            regf[1] <= 8'd0;
            regf[2] <= 8'd0;
            regf[3] <= 8'd0;
        end else if (start) begin
            state  <= S_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
            first  <= 1'b1;
        end else if (stop) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if ({sh[6:0]} == 7'h1E) begin
                                rd    <= sda_f;
                                state <= S_AKA_P;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_AKA_P: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_AKA_H;
                    end
                end

                S_AKA_H: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (rd) begin
                            sda_o <= rdata[7];
                            txsh  <= {rdata[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if (first) begin
                                ptr   <= {sh[6:0], sda_f};
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: regf[0] <= {sh[6:0], sda_f};
                                    8'd1: regf[1] <= {sh[6:0], sda_f};
                                    8'd2: regf[2] <= {sh[6:0], sda_f};
                                    8'd3: regf[3] <= {sh[6:0], sda_f};
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            state <= S_AKD_P;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_AKD_P: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_AKD_H;
                    end
                end

                S_AKD_H: begin
                    if (scl_fall) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 3'd0;
                        state  <= S_RX;
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_TXACK;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end else if (scl_fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end

                S_TXACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                    end else if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            state <= S_TXLD;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                S_TXLD: begin
                    if (scl_fall) begin
                        sda_o  <= rdata[7];
                        txsh   <= {rdata[6:0], 1'b0};
                        ptr    <= ptr + 8'd1;
                        bitcnt <= 3'd0;
                        state  <= S_TX;
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
