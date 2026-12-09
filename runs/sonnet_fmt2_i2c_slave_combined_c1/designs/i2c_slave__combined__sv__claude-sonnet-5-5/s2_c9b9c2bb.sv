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
        S_IGN  = 3'd0,
        S_ADDR = 3'd1,
        S_AWR  = 3'd2,
        S_ARD  = 3'd3,
        S_PTR  = 3'd4,
        S_WR   = 3'd5,
        S_RD   = 3'd6
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] tx;
    logic [3:0] bc;
    logic       mack;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = regs[0];
            8'd1:    rd_val = regs[1];
            8'd2:    rd_val = regs[2];
            8'd3:    rd_val = regs[3];
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    logic start_c, stop_c, scl_rise, scl_fall;
    always_comb begin
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            state   <= S_IGN;
            sda_o   <= 1'b1;
            bc      <= 4'd0;
            mack    <= 1'b0;
            shreg   <= 8'h00;
            tx      <= 8'h00;
        end else begin
            // synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            // glitch filters: need 5 consecutive differing samples
            if (scl_s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else scl_cnt <= scl_cnt + 3'd1;

            if (sda_s2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else sda_cnt <= sda_cnt + 3'd1;

            if (start_c) begin
                state <= S_ADDR;
                bc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                bc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_PTR, S_WR: begin
                        if (bc < 4'd8) shreg <= {shreg[6:0], sda_f};
                        if (bc != 4'd9) bc <= bc + 4'd1;
                    end
                    S_RD: begin
                        if (bc == 4'd8) mack <= ~sda_f;
                        if (bc != 4'd9) bc <= bc + 4'd1;
                    end
                    S_AWR, S_ARD: begin
                        if (bc != 4'd9) bc <= bc + 4'd1;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                if (bc == 4'd8) begin
                    case (state)
                        S_ADDR: begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= shreg[0] ? S_ARD : S_AWR;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                        S_PTR: begin
                            ptr   <= shreg;
                            sda_o <= 1'b0;
                        end
                        S_WR: begin
                            if (ptr[7:2] == 6'd0) regs[ptr[1:0]] <= shreg;
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end
                        S_RD: begin
                            sda_o <= 1'b1;
                        end
                        default: ;
                    endcase
                end else if (bc == 4'd9) begin
                    bc <= 4'd0;
                    case (state)
                        S_AWR: begin
                            state <= S_PTR;
                            sda_o <= 1'b1;
                        end
                        S_ARD: begin
                            state <= S_RD;
                            tx    <= rd_val;
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                        end
                        S_PTR: begin
                            state <= S_WR;
                            sda_o <= 1'b1;
                        end
                        S_WR: begin
                            sda_o <= 1'b1;
                        end
                        S_RD: begin
                            if (mack) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_IGN;
                                sda_o <= 1'b1;
                            end
                        end
                        default: ;
                    endcase
                end else if (state == S_RD && bc != 4'd0 && bc < 4'd8) begin
                    sda_o <= tx[~bc[2:0]];
                end
            end
        end
    end

endmodule
