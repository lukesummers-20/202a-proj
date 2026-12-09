module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] c;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            c    <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                c <= 3'd0;
            end else if (c == 3'd4) begin
                dout <= s2;
                c    <= 3'd0;
            end else begin
                c <= c + 3'd1;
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
        S_ACK_ADDR,
        S_PTR,
        S_DATA,
        S_ACK_W,
        S_TX,
        S_RACK,
        S_RACKD
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_ev, stop_ev;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = scl_f & sda_p & ~sda_f;
    assign stop_ev  = scl_f & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       rw;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
            cnt   <= 4'd0;
            sh    <= 8'h00;
            rw    <= 1'b0;
            ptr   <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            if (start_ev) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_PTR, S_DATA: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) begin
                                sh  <= {sh[6:0], sda_f};
                                cnt <= cnt + 4'd1;
                            end
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            case (state)
                                S_ADDR: begin
                                    if (sh[7:1] == 7'h3C) begin
                                        sda_o <= 1'b0;
                                        rw    <= sh[0];
                                        state <= S_ACK_ADDR;
                                    end else begin
                                        sda_o <= 1'b1;
                                        state <= S_IDLE;
                                    end
                                end
                                S_PTR: begin
                                    ptr   <= sh;
                                    sda_o <= 1'b0;
                                    state <= S_ACK_W;
                                end
                                default: begin
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= sh;
                                            2'd1: reg1_o <= sh;
                                            2'd2: reg2_o <= sh;
                                            default: reg3_o <= sh;
                                        endcase
                                    end
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= 1'b0;
                                    state <= S_ACK_W;
                                end
                            endcase
                        end
                    end

                    S_ACK_ADDR: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                sh    <= rdata;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rdata[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_PTR;
                            end
                        end
                    end

                    S_ACK_W: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_DATA;
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RACK;
                            end else begin
                                sda_o <= sh[6];
                                sh    <= {sh[6:0], 1'b0};
                            end
                        end
                    end

                    S_RACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_RACKD;
                        end
                    end

                    S_RACKD: begin
                        if (scl_fall) begin
                            cnt   <= 4'd0;
                            sh    <= rdata;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rdata[7];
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
