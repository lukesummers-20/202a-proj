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

    // ------------------------------------------------------------------
    // Input synchronizers + glitch filters (6 consecutive differing samples
    // are needed to accept a change)
    // ------------------------------------------------------------------
    logic       scl_s1, scl_s2, scl_f, scl_q;
    logic       sda_s1, sda_s2, sda_f, sda_q;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_q <= 1'b1; scl_cnt <= 3'd0;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_q <= 1'b1; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_q  <= scl_f;
            sda_q  <= sda_f;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd5) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd5) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        start_c  = scl_f & ~sda_f & sda_q;
        stop_c   = scl_f & sda_f & ~sda_q;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_WPTR,
        S_WDATA,
        S_ACK_W,
        S_ACK_D,
        S_TX,
        S_RACK,
        S_RLOAD
    } st_t;

    st_t       state, nxt;
    logic [2:0] cnt;
    logic [2:0] idx;
    logic [6:0] shift;
    logic [7:0] ptr;
    logic [7:0] txb;
    logic [7:0] r0, r1, r2, r3;

    logic [7:0] rdval;
    logic [7:0] rxbyte;

    always_comb begin
        rxbyte = {shift, sda_f};
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            nxt   <= S_IDLE;
            sda_o <= 1'b1;
            cnt   <= 3'd0;
            idx   <= 3'd0;
            shift <= 7'd0;
            ptr   <= 8'd0;
            txb   <= 8'd0;
            r0    <= 8'd0;
            r1    <= 8'd0;
            r2    <= 8'd0;
            r3    <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 3'd0;
            end else if (stop_c) begin
                state <= S_IDLE;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (scl_fall) sda_o <= 1'b1;
                    end

                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (scl_rise) begin
                            shift <= {shift[5:0], sda_f};
                            cnt   <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                case (state)
                                    S_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            state <= S_ACK_W;
                                            nxt   <= rxbyte[0] ? S_TX : S_WPTR;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    S_WPTR: begin
                                        ptr   <= rxbyte;
                                        state <= S_ACK_W;
                                        nxt   <= S_WDATA;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: r0 <= rxbyte;
                                            8'd1: r1 <= rxbyte;
                                            8'd2: r2 <= rxbyte;
                                            8'd3: r3 <= rxbyte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACK_W;
                                        nxt   <= S_WDATA;
                                    end
                                endcase
                            end
                        end else if (scl_fall) begin
                            sda_o <= 1'b1;
                        end
                    end

                    S_ACK_W: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK_D;
                        end
                    end

                    S_ACK_D: begin
                        if (scl_fall) begin
                            cnt <= 3'd0;
                            if (nxt == S_TX) begin
                                txb   <= rdval;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rdval[7];
                                idx   <= 3'd7;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (idx == 3'd0) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                            end else begin
                                idx   <= idx - 3'd1;
                                sda_o <= txb[idx - 3'd1];
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_RLOAD;
                        end
                    end

                    S_RLOAD: begin
                        if (scl_fall) begin
                            txb   <= rdval;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rdval[7];
                            idx   <= 3'd7;
                            state <= S_TX;
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

endmodule
