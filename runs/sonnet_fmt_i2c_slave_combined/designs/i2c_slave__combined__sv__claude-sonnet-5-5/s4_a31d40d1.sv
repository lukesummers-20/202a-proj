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

    // Synchronizer + glitch filter: output changes only after the input has
    // differed from it for 6 consecutive clk cycles.
    logic scl_f, sda_f;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_p, sda_p;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    typedef enum logic [2:0] {
        S_IGNORE = 3'd0,
        S_ADDR   = 3'd1,
        S_WPTR   = 3'd2,
        S_WDATA  = 3'd3,
        S_RDLOAD = 3'd4,
        S_READ   = 3'd5,
        S_RACK   = 3'd6
    } state_t;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       macked;

    logic [7:0] rv;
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

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IGNORE;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            macked <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGNORE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt < 4'd8) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                    S_RACK: macked <= ~sda_f;
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                cnt   <= 4'd9;
                                if (shift[0]) begin
                                    state <= S_RDLOAD;
                                    tx    <= rv;
                                    ptr   <= ptr + 8'd1;
                                end else begin
                                    state <= S_WPTR;
                                end
                            end else begin
                                state <= S_IGNORE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_WPTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= shift;
                            sda_o <= 1'b0;
                            state <= S_WDATA;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shift;
                                8'd1: reg1_o <= shift;
                                8'd2: reg2_o <= shift;
                                8'd3: reg3_o <= shift;
                                default: ;
                            endcase
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_RDLOAD: begin
                        sda_o <= tx[7];
                        state <= S_READ;
                        cnt   <= 4'd1;
                    end
                    S_READ: begin
                        if (cnt < 4'd8) begin
                            sda_o <= tx[3'd7 - cnt[2:0]];
                            cnt   <= cnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RACK;
                        end
                    end
                    S_RACK: begin
                        if (macked) begin
                            tx    <= rv;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rv[7];
                            state <= S_READ;
                            cnt   <= 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IGNORE;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule

module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [2:0] c;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
            c  <= 3'd0;
            q  <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (c == 3'd5) begin
                    q <= s2;
                    c <= 3'd0;
                end else begin
                    c <= c + 3'd1;
                end
            end else begin
                c <= 3'd0;
            end
        end
    end
endmodule
