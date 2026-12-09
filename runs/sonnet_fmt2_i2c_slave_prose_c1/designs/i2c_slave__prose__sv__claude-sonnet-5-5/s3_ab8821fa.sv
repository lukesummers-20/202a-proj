module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= s2;
                cnt  <= 3'd0;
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

    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_AACK_PRE,
        S_AACK,
        S_RX,
        S_WACK_PRE,
        S_WACK,
        S_TX,
        S_TX_END,
        S_MACK,
        S_MACK_END
    } state_t;

    state_t state;

    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] cnt;
    logic [7:0] sh;
    logic [7:0] ptr;
    logic       rw;
    logic       is_ptr;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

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

    logic [7:0] newbyte;
    always_comb newbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            cnt    <= 3'd0;
            sh     <= 8'h00;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            is_ptr <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            sh  <= newbyte;
                            cnt <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                if (newbyte[7:1] == 7'h1E) begin // 0x3C
                                    rw    <= newbyte[0];
                                    state <= S_AACK_PRE;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end
                        end
                    end

                    S_AACK_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_AACK;
                        end
                    end

                    S_AACK: begin
                        if (scl_fall) begin
                            cnt <= 3'd0;
                            if (rw) begin
                                sh    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                is_ptr <= 1'b1;
                                state  <= S_RX;
                            end
                        end
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            sh  <= newbyte;
                            cnt <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                if (is_ptr) begin
                                    ptr    <= newbyte;
                                    is_ptr <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= newbyte;
                                        8'd1: reg1_o <= newbyte;
                                        8'd2: reg2_o <= newbyte;
                                        8'd3: reg3_o <= newbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                state <= S_WACK_PRE;
                            end
                        end
                    end

                    S_WACK_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_WACK;
                        end
                    end

                    S_WACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX;
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                ptr   <= ptr + 8'd1;
                                state <= S_TX_END;
                            end
                        end else if (scl_fall) begin
                            sh    <= {sh[6:0], 1'b0};
                            sda_o <= sh[6];
                        end
                    end

                    S_TX_END: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= S_MACK_END;
                            else        state <= S_IDLE;
                        end
                    end

                    S_MACK_END: begin
                        if (scl_fall) begin
                            sh    <= rd_val;
                            sda_o <= rd_val[7];
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
