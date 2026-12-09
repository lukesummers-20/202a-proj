module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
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

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_RX    = 3'd1,  // receiving a byte
        S_ACK   = 3'd2,  // low phase: drive acknowledge
        S_ACKHI = 3'd3,  // acknowledge pulse high
        S_TX    = 3'd4,  // transmitting a byte
        S_TXACK = 3'd5   // master acknowledge slot
    } state_t;

    state_t    state;
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [3:0] bitcnt;
    logic       in_addr;
    logic       first;
    logic       rw;
    logic       nack;
    logic       scl_f;
    logic       sda_f;
    logic       scl_p;
    logic       sda_p;
    logic       sclr_c;
    logic       sclf_c;
    logic       start_c;
    logic       stop_c;
    logic [7:0] rxbyte;
    logic [7:0] rd_val;

    i2c_glitch_filter u_scl_filter (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );

    i2c_glitch_filter u_sda_filter (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    assign sclr_c  = scl_f & ~scl_p;
    assign sclf_c  = ~scl_f & scl_p;
    assign start_c = ~sda_f & sda_p & scl_f;
    assign stop_c  = sda_f & ~sda_p & scl_f;

    always_comb begin
        rxbyte = {shreg[6:0], sda_f};
    end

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
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            shreg   <= 8'd0;
            bitcnt  <= 4'd0;
            in_addr <= 1'b1;
            first   <= 1'b0;
            rw      <= 1'b0;
            nack    <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= S_RX;
                bitcnt  <= 4'd0;
                in_addr <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        // ignore bus until START
                    end

                    S_RX: begin
                        if (sclr_c) begin
                            shreg <= rxbyte;
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                if (in_addr) begin
                                    if (rxbyte[7:1] == 7'h3C) begin
                                        state   <= S_ACK;
                                        rw      <= rxbyte[0];
                                        in_addr <= 1'b0;
                                        first   <= 1'b1;
                                    end else begin
                                        state <= S_IDLE;
                                    end
                                end else begin
                                    state <= S_ACK;
                                    if (first) begin
                                        ptr   <= rxbyte;
                                        first <= 1'b0;
                                    end else begin
                                        ptr <= ptr + 8'd1;
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            8'd3: reg3_o <= rxbyte;
                                            default: ;
                                        endcase
                                    end
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    S_ACK: begin
                        if (sclf_c) begin
                            sda_o <= 1'b0;
                            state <= S_ACKHI;
                        end
                    end

                    S_ACKHI: begin
                        if (sclf_c) begin
                            bitcnt <= 4'd0;
                            if (rw) begin
                                sda_o <= rd_val[7];
                                shreg <= {rd_val[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (sclr_c) begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                        if (sclf_c) begin
                            if (bitcnt == 4'd8) begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_TXACK;
                            end else begin
                                sda_o <= shreg[7];
                                shreg <= {shreg[6:0], 1'b0};
                            end
                        end
                    end

                    S_TXACK: begin
                        if (sclr_c) begin
                            nack <= sda_f;
                        end
                        if (sclf_c) begin
                            if (!nack) begin
                                sda_o  <= rd_val[7];
                                shreg  <= {rd_val[6:0], 1'b0};
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd0;
                                state  <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
