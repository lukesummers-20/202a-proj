module i2c_line_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       d_s1;
    logic       d_s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            d_s1 <= 1'b1;
            d_s2 <= 1'b1;
            q    <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            d_s1 <= d;
            d_s2 <= d_s1;
            if (d_s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= d_s2;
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
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_WRITE_RX,
        S_WRITE_ACK,
        S_READ_TX,
        S_READ_ACK
    } state_t;

    state_t     state;
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       dir_rd;
    logic       first;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] readdata;

    i2c_line_filter u_scl_f (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_line_filter u_sda_f (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = scl_f & ~sda_f & sda_p;
        stop_ev  = scl_f & sda_f & ~sda_p;
    end

    always_comb begin
        case (ptr)
            8'd0:    readdata = reg0_o;
            8'd1:    readdata = reg1_o;
            8'd2:    readdata = reg2_o;
            8'd3:    readdata = reg3_o;
            8'd4:    readdata = reg4_i;
            8'd5:    readdata = reg5_i;
            8'd6:    readdata = reg6_i;
            8'd7:    readdata = reg7_i;
            default: readdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            sh     <= 8'd0;
            cnt    <= 4'd0;
            dir_rd <= 1'b0;
            first  <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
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

                S_ADDR: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        if (sh[7:1] == 7'h3C) begin
                            sda_o  <= 1'b0;
                            dir_rd <= sh[0];
                            state  <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        if (dir_rd) begin
                            sh    <= readdata;
                            sda_o <= readdata[7];
                            cnt   <= 4'd1;
                            state <= S_READ_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            first <= 1'b1;
                            state <= S_WRITE_RX;
                        end
                    end
                end

                S_WRITE_RX: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WRITE_ACK;
                        if (first) begin
                            ptr   <= sh;
                            first <= 1'b0;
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
                    end
                end

                S_WRITE_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        state <= S_WRITE_RX;
                    end
                end

                S_READ_TX: begin
                    if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= S_READ_ACK;
                        end else begin
                            sda_o <= sh[6];
                            sh    <= {sh[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                end

                S_READ_ACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            state <= S_IDLE;
                        end
                    end else if (scl_fall) begin
                        sh    <= readdata;
                        sda_o <= readdata[7];
                        cnt   <= 4'd1;
                        state <= S_READ_TX;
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
