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
        S_WPTR,
        S_WDATA,
        S_RFIRST,
        S_RDATA
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       mack;
    logic [7:0] tx;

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

    logic start_c, stop_c, rise_c, fall_c;
    always_comb begin
        start_c = scl_f & sda_p & ~sda_f;
        stop_c  = scl_f & ~sda_p & sda_f;
        rise_c  = ~scl_p & scl_f;
        fall_c  = scl_p & ~scl_f;
    end

    // input synchronizers and glitch filters
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_c  <= 3'd0; sda_c  <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    // protocol engine
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IDLE;
            cnt    <= 4'd0;
            sda_o  <= 1'b1;
            sh     <= 8'h00;
            tx     <= 8'h00;
            mack   <= 1'b0;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (rise_c) begin
                case (state)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end
                    end
                    S_RDATA: begin
                        if (cnt < 4'd8) cnt <= cnt + 4'd1;
                        else if (cnt == 4'd9) mack <= ~sda_f;
                    end
                    default: ;
                endcase
            end else if (fall_c) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                cnt   <= 4'd9;
                                state <= sh[0] ? S_RFIRST : S_WPTR;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_WPTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                            state <= S_WDATA;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_WDATA: begin
                        if (cnt == 4'd8) begin
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_RFIRST: begin
                        if (cnt == 4'd9) begin
                            tx    <= rd_val;
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= S_RDATA;
                        end
                    end
                    S_RDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            if (mack) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
