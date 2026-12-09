module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] cnt;
    logic       filt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            cnt  <= 3'd0;
            filt <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == filt) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                filt <= s2;
                cnt  <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end

    assign dout = filt;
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

    typedef enum logic [1:0] {IDLE, ADDR, RX, TX} state_t;

    state_t     state;
    logic [3:0] bit_idx;
    logic [7:0] sh;
    logic [7:0] tx_byte;
    logic [7:0] ptr;
    logic       is_ptr;
    logic       rw;
    logic [7:0] rd_val;

    logic scl_f, sda_f;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, sda_fall, sda_rise;
    logic start_ev, stop_ev;

    i2c_glitch_filter u_scl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_sda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign sda_fall = ~sda_f & sda_q;
    assign sda_rise = sda_f & ~sda_q;
    assign start_ev = sda_fall & scl_f;
    assign stop_ev  = sda_rise & scl_f;

    // Register read mux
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
            state   <= IDLE;
            bit_idx <= 4'd0;
            sh      <= 8'd0;
            tx_byte <= 8'd0;
            ptr     <= 8'd0;
            is_ptr  <= 1'b0;
            rw      <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_ev) begin
            state   <= ADDR;
            bit_idx <= 4'd0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state   <= IDLE;
            bit_idx <= 4'd0;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // ignore everything until the next START
                end

                ADDR: begin
                    if (scl_rise) begin
                        if (bit_idx < 4'd8) sh <= {sh[6:0], sda_f};
                        bit_idx <= bit_idx + 4'd1;
                    end
                    if (scl_fall) begin
                        if (bit_idx == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o  <= 1'b0;
                                rw     <= sh[0];
                                is_ptr <= 1'b1;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end else if (bit_idx == 4'd9) begin
                            bit_idx <= 4'd0;
                            sda_o   <= 1'b1;
                            if (rw) begin
                                state   <= TX;
                                tx_byte <= rd_val;
                                sda_o   <= rd_val[7];
                            end else begin
                                state <= RX;
                            end
                        end
                    end
                end

                RX: begin
                    if (scl_rise) begin
                        if (bit_idx < 4'd8) sh <= {sh[6:0], sda_f};
                        bit_idx <= bit_idx + 4'd1;
                    end
                    if (scl_fall) begin
                        if (bit_idx == 4'd8) begin
                            sda_o <= 1'b0;   // acknowledge
                            if (is_ptr) begin
                                ptr    <= sh;
                                is_ptr <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                            end
                        end else if (bit_idx == 4'd9) begin
                            bit_idx <= 4'd0;
                            sda_o   <= 1'b1;
                        end
                    end
                end

                TX: begin
                    if (scl_rise) begin
                        bit_idx <= bit_idx + 4'd1;
                        if (bit_idx == 4'd8) begin
                            // master acknowledge bit sampled
                            ptr <= ptr + 8'd1;
                            if (sda_f) begin
                                state <= IDLE;   // no ACK: stop sending
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    if (scl_fall) begin
                        if (bit_idx == 4'd9) begin
                            bit_idx <= 4'd0;
                            tx_byte <= rd_val;
                            sda_o   <= rd_val[7];
                        end else if (bit_idx == 4'd8) begin
                            sda_o <= 1'b1;   // release for master ACK
                        end else if (bit_idx >= 4'd1 && bit_idx <= 4'd7) begin
                            sda_o <= tx_byte[3'd7 - bit_idx[2:0]];
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
