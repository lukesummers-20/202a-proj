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
        ST_IGN,
        ST_ADDR,
        ST_WPTR,
        ST_WDATA,
        ST_RDATA
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [3:0] b;
    logic [7:0] shreg;
    logic [7:0] txb;
    logic [7:0] ptr;
    logic       first;
    logic       mack;

    logic scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] rdata;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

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
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            state   <= ST_IGN;
            b       <= 4'd0;
            shreg   <= 8'h00;
            txb     <= 8'h00;
            ptr     <= 8'h00;
            first   <= 1'b0;
            mack    <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            // synchronize
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filter: input must differ from output for 5 consecutive cycles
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

            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= ST_ADDR;
                b     <= 4'd0;
                sda_o <= 1'b1;
                first <= 1'b0;
            end else if (stop_c) begin
                state <= ST_IGN;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (b < 4'd9) b <= b + 4'd1;
                if (b < 4'd8) shreg <= {shreg[6:0], sda_f};
                if (state == ST_RDATA && b == 4'd8) mack <= ~sda_f;
            end else if (scl_fall) begin
                case (state)
                    ST_ADDR: begin
                        if (b == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                if (shreg[0]) begin
                                    state <= ST_RDATA;
                                    first <= 1'b1;
                                end else begin
                                    state <= ST_WPTR;
                                end
                            end else begin
                                state <= ST_IGN;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    ST_WPTR: begin
                        if (b == 4'd8) begin
                            ptr   <= shreg;
                            sda_o <= 1'b0;
                            state <= ST_WDATA;
                        end else if (b == 4'd9) begin
                            sda_o <= 1'b1;
                            b     <= 4'd0;
                        end
                    end
                    ST_WDATA: begin
                        if (b == 4'd8) begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0:    reg0_o <= shreg;
                                8'd1:    reg1_o <= shreg;
                                8'd2:    reg2_o <= shreg;
                                8'd3:    reg3_o <= shreg;
                                default: ;
                            endcase
                        end else if (b == 4'd9) begin
                            sda_o <= 1'b1;
                            b     <= 4'd0;
                        end
                    end
                    ST_RDATA: begin
                        if (b >= 4'd1 && b <= 4'd7) begin
                            sda_o <= txb[~b[2:0]];
                        end else if (b == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end else if (b == 4'd9) begin
                            if (first || mack) begin
                                txb   <= rdata;
                                sda_o <= rdata[7];
                                b     <= 4'd0;
                                first <= 1'b0;
                            end else begin
                                state <= ST_IGN;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
