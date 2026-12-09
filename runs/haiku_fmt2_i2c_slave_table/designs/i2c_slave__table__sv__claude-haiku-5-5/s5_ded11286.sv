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

    typedef enum logic [2:0] {S_IDLE, S_ADDR, S_AACK, S_WR, S_RD} state_t;
    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_prev, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, sda_rise, sda_fall;
    logic start_ev, stop_ev;

    logic [3:0] bitcnt;
    logic [7:0] shreg, txsh, ptr, rv;
    logic       dir, first;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            scl_s1   <= scl;
            scl_s2   <= scl_s1;
            sda_s1   <= sda_i;
            sda_s2   <= sda_s1;
            scl_prev <= scl_f;
            sda_prev <= sda_f;

            if (scl_s2 == scl_f)
                scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else
                scl_cnt <= scl_cnt + 3'd1;

            if (sda_s2 == sda_f)
                sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else
                sda_cnt <= sda_cnt + 3'd1;
        end
    end

    always_comb begin
        scl_rise  = scl_f & ~scl_prev;
        scl_fall  = ~scl_f & scl_prev;
        sda_rise  = sda_f & ~sda_prev;
        sda_fall  = ~sda_f & sda_prev;
        start_ev  = sda_fall & scl_f;
        stop_ev   = sda_rise & scl_f;
    end

    // read value of the register selected by the pointer
    always_comb begin
        case (ptr)
            8'd0:    rv = reg0_o;
            8'd1:    rv = reg1_o;
            8'd2:    rv = reg2_o;
            8'd3:    rv = reg3_o;
            8'd4:    rv = reg4_i;
            8'd5:    rv = reg5_i;
            8'd6:    rv = reg6_i;
            8'd7:    rv = reg7_i;
            default: rv = 8'h00;
        endcase
    end

    // protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            ptr    <= 8'h00;
            dir    <= 1'b0;
            first  <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
        end else if (stop_ev) begin
            state  <= S_IDLE;
        end else begin
            case (state)
                S_IDLE: begin
                    if (scl_fall)
                        sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        if (bitcnt != 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                    if (scl_fall && bitcnt == 4'd8) begin
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            dir   <= shreg[0];
                            first <= 1'b1;
                            state <= S_AACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_AACK: begin
                    if (scl_rise) begin
                        bitcnt <= 4'd0;
                        if (dir) begin
                            state <= S_RD;
                            txsh  <= rv;
                            ptr   <= ptr + 8'd1;
                        end else begin
                            state <= S_WR;
                        end
                    end
                end

                S_WR: begin
                    if (scl_rise) begin
                        if (bitcnt != 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                        end
                    end
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else if (bitcnt == 4'd0) begin
                            sda_o <= 1'b1;
                        end
                    end
                end

                S_RD: begin
                    if (scl_rise) begin
                        if (bitcnt != 4'd8) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                            if (sda_f) begin
                                // master did not acknowledge
                                state <= S_IDLE;
                            end else begin
                                txsh <= rv;
                                ptr  <= ptr + 8'd1;
                            end
                        end
                    end
                    if (scl_fall) begin
                        if (bitcnt == 4'd8)
                            sda_o <= 1'b1;
                        else
                            sda_o <= txsh[3'd7 - bitcnt[2:0]];
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
