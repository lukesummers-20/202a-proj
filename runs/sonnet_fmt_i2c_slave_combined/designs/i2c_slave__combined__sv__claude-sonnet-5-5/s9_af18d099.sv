module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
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
    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACKW, S_ACK, S_TX, S_MACK, S_MACK2} state_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;

    state_t state;
    kind_t  kind;

    logic scl_f, sda_f, scl_p, sda_p;
    i2c_filt u_fs (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fd (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = sda_p & ~sda_f & scl_f;
    assign stop_c   = ~sda_p & sda_f & scl_f;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       rw;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IDLE;
            kind   <= K_ADDR;
            sda_o  <= 1'b1;
            ptr    <= 8'h00;
            sh     <= 8'h00;
            cnt    <= 4'd0;
            rw     <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_RX;
                kind  <= K_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: sda_o <= 1'b1;

                    S_RX: begin
                        if (scl_rise) begin
                            sh <= {sh[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_ACKW;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_ACKW: begin
                        if (scl_fall) begin
                            case (kind)
                                K_ADDR: begin
                                    if (sh[7:1] == 7'h3C) begin
                                        sda_o <= 1'b0;
                                        rw    <= sh[0];
                                        kind  <= K_PTR;
                                        state <= S_ACK;
                                    end else begin
                                        sda_o <= 1'b1;
                                        state <= S_IDLE;
                                    end
                                end
                                K_PTR: begin
                                    ptr   <= sh;
                                    sda_o <= 1'b0;
                                    kind  <= K_DATA;
                                    state <= S_ACK;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: reg0_o <= sh;
                                        8'd1: reg1_o <= sh;
                                        8'd2: reg2_o <= sh;
                                        8'd3: reg3_o <= sh;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                end
                            endcase
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (rw) begin
                                sda_o <= rd_val[7];
                                sh    <= {rd_val[6:0], 1'b0};
                                cnt   <= 4'd1;
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                sda_o <= sh[7];
                                sh    <= {sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_MACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_MACK2;
                        end
                    end

                    S_MACK2: begin
                        if (scl_fall) begin
                            sda_o <= rd_val[7];
                            sh    <= {rd_val[6:0], 1'b0};
                            cnt   <= 4'd1;
                            ptr   <= ptr + 8'd1;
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
