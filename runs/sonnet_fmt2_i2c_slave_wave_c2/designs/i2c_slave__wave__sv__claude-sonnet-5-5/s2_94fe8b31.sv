module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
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

    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RDFIRST, RDATA} state_t;

    state_t state;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] txd;
    logic [7:0] ptr;
    logic       nack;

    logic scl_f, sda_f;
    logic scl_prev, sda_prev;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = scl_f & sda_prev & ~sda_f;
        stop_c   = scl_f & ~sda_prev & sda_f;
    end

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
            state    <= IDLE;
            cnt      <= 4'd0;
            shift    <= 8'd0;
            txd      <= 8'd0;
            ptr      <= 8'd0;
            nack     <= 1'b1;
            sda_o    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
            if (start_c) begin
                state <= ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (state != IDLE) begin
                if (scl_rise) begin
                    if (cnt <= 4'd7) begin
                        shift <= {shift[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (cnt == 4'd9) begin
                        nack <= sda_f;
                        cnt  <= 4'd10;
                    end
                end else if (scl_fall) begin
                    if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        case (state)
                            ADDR: begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    state <= shift[0] ? RDFIRST : WPTR;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= IDLE;
                                end
                            end
                            WPTR: begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                                state <= WDATA;
                            end
                            WDATA: begin
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                            end
                            RDFIRST, RDATA: begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                            end
                            default: sda_o <= 1'b1;
                        endcase
                    end else if (cnt == 4'd10) begin
                        cnt <= 4'd0;
                        case (state)
                            RDFIRST: begin
                                txd   <= rv;
                                sda_o <= rv[7];
                                state <= RDATA;
                            end
                            RDATA: begin
                                if (!nack) begin
                                    txd   <= rv;
                                    sda_o <= rv[7];
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= IDLE;
                                end
                            end
                            default: sda_o <= 1'b1;
                        endcase
                    end else if (cnt >= 4'd1 && cnt <= 4'd7 && state == RDATA) begin
                        sda_o <= txd[~cnt[2:0]];
                    end
                end
            end
        end
    end

endmodule
