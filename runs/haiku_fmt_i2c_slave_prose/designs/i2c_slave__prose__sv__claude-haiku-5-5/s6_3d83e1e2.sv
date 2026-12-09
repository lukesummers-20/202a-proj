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
        S_ADDR_ACK,
        S_ADDR_HOLD,
        S_WR_RX,
        S_WR_ACK,
        S_WR_HOLD,
        S_RD_TX,
        S_RD_ACK
    } state_t;

    state_t      state;
    logic [7:0]  wr [0:3];
    logic [7:0]  ptr;
    logic [7:0]  rxb;
    logic [3:0]  bc;
    logic        is_read;
    logic        have_ptr;
    logic        mack;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_q;
    logic sda_s1, sda_s2, sda_f, sda_q;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, start_ev, stop_ev;

    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_ev = sda_q & ~sda_f & scl_f;
    assign stop_ev  = ~sda_q & sda_f & scl_f;

    assign reg0_o = wr[0];
    assign reg1_o = wr[1];
    assign reg2_o = wr[2];
    assign reg3_o = wr[3];

    function automatic logic [7:0] rd_mem(input logic [7:0] a);
        case (a)
            8'd0:    rd_mem = wr[0];
            8'd1:    rd_mem = wr[1];
            8'd2:    rd_mem = wr[2];
            8'd3:    rd_mem = wr[3];
            8'd4:    rd_mem = reg4_i;
            8'd5:    rd_mem = reg5_i;
            8'd6:    rd_mem = reg6_i;
            8'd7:    rd_mem = reg7_i;
            default: rd_mem = 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            ptr      <= 8'd0;
            rxb      <= 8'd0;
            bc       <= 4'd0;
            is_read  <= 1'b0;
            have_ptr <= 1'b0;
            mack     <= 1'b0;
            wr[0]    <= 8'd0;
            wr[1]    <= 8'd0;
            wr[2]    <= 8'd0;
            wr[3]    <= 8'd0;
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            scl_f    <= 1'b1;
            scl_cnt  <= 3'd0;
            scl_q    <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            sda_f    <= 1'b1;
            sda_cnt  <= 3'd0;
            sda_q    <= 1'b1;
        end else begin
            // synchronize inputs
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filter: a level change must persist for 5 cycles
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_q <= scl_f;
            sda_q <= sda_f;

            // protocol state machine
            if (start_ev) begin
                state <= S_ADDR;
                bc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        // ignore everything until next START
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            rxb <= {rxb[6:0], sda_f};
                            bc  <= bc + 4'd1;
                            if (bc == 4'd7) state <= S_ADDR_ACK;
                        end
                    end

                    S_ADDR_ACK: begin
                        if (scl_fall) begin
                            if (rxb[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                is_read <= rxb[0];
                                state   <= S_ADDR_HOLD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ADDR_HOLD: begin
                        if (scl_fall) begin
                            if (is_read) begin
                                sda_o <= rd_mem(ptr)[7];
                                bc    <= 4'd1;
                                state <= S_RD_TX;
                            end else begin
                                sda_o    <= 1'b1;
                                have_ptr <= 1'b0;
                                bc       <= 4'd0;
                                state    <= S_WR_RX;
                            end
                        end
                    end

                    S_WR_RX: begin
                        if (scl_rise) begin
                            rxb <= {rxb[6:0], sda_f};
                            bc  <= bc + 4'd1;
                            if (bc == 4'd7) state <= S_WR_ACK;
                        end
                    end

                    S_WR_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_WR_HOLD;
                            if (!have_ptr) begin
                                ptr      <= rxb;
                                have_ptr <= 1'b1;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: wr[0] <= rxb;
                                        2'd1: wr[1] <= rxb;
                                        2'd2: wr[2] <= rxb;
                                        default: wr[3] <= rxb;
                                    endcase
                                end
                            end
                        end
                    end

                    S_WR_HOLD: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            bc    <= 4'd0;
                            state <= S_WR_RX;
                        end
                    end

                    S_RD_TX: begin
                        if (scl_fall) begin
                            if (bc == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_RD_ACK;
                            end else begin
                                sda_o <= rd_mem(ptr)[3'd7 - bc[2:0]];
                                bc    <= bc + 4'd1;
                            end
                        end
                    end

                    S_RD_ACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end else if (scl_fall) begin
                            ptr <= ptr + 8'd1;
                            if (mack) begin
                                sda_o <= rd_mem(ptr + 8'd1)[7];
                                bc    <= 4'd1;
                                state <= S_RD_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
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
