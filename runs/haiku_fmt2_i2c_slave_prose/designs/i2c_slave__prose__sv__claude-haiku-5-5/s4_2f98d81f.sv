module i2c_in_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,     // raw asynchronous input
    output logic q      // synchronized, glitch-filtered output
);
    logic s1, s2;
    logic f;
    logic [2:0] c;

    // A change must persist for 5 consecutive clk samples before it is accepted,
    // so pulses of 4 clk cycles or fewer are ignored.
    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
            f  <= 1'b1;
            c  <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != f) begin
                if (c == 3'd4) begin
                    f <= s2;
                    c <= 3'd0;
                end else begin
                    c <= c + 3'd1;
                end
            end else begin
                c <= 3'd0;
            end
        end
    end

    assign q = f;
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

    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_ADDR = 2'd1,
        S_WRX  = 2'd2,
        S_RTX  = 2'd3
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    logic [3:0] cnt;      // rising edges seen in current byte (8 = ack clock)
    logic [7:0] sh;       // receive shift register
    logic [7:0] txsh;     // transmit shift register
    logic [7:0] ptr;      // register pointer
    logic [7:0] rv;       // register value selected by pointer
    logic [7:0] rxb;      // complete byte when 8th bit is sampled
    logic       match;    // address match
    logic       first;    // next write byte is the pointer byte

    logic [7:0] r0, r1, r2, r3;

    i2c_in_filter u_scl_f (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_in_filter u_sda_f (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = ~sda_f & sda_p & scl_f;
    assign stop_ev  =  sda_f & ~sda_p & scl_f;

    always_comb begin
        rxb   = {sh[6:0], sda_f};
        match = (rxb[7:1] == 7'h3C);
    end

    always_comb begin
        case (ptr)
            8'd0:    rv = r0;
            8'd1:    rv = r1;
            8'd2:    rv = r2;
            8'd3:    rv = r3;
            8'd4:    rv = reg4_i;
            8'd5:    rv = reg5_i;
            8'd6:    rv = reg6_i;
            8'd7:    rv = reg7_i;
            default: rv = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            cnt   <= 4'd0;
            sh    <= 8'd0;
            txsh  <= 8'd0;
            ptr   <= 8'd0;
            first <= 1'b0;
            r0    <= 8'd0;
            r1    <= 8'd0;
            r2    <= 8'd0;
            r3    <= 8'd0;
            sda_o <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                first <= 1'b1;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR: begin
                        if (cnt < 4'd8) begin
                            sh  <= rxb;
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7 && !match)
                                state <= S_IDLE;
                        end else begin
                            cnt <= 4'd0;
                            if (sh[0]) begin
                                state <= S_RTX;
                                txsh  <= rv;
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_WRX;
                            end
                        end
                    end

                    S_WRX: begin
                        if (cnt < 4'd8) begin
                            sh  <= rxb;
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                if (first) begin
                                    ptr   <= rxb;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: r0 <= rxb;
                                        8'd1: r1 <= rxb;
                                        8'd2: r2 <= rxb;
                                        8'd3: r3 <= rxb;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end else begin
                            cnt <= 4'd0;
                        end
                    end

                    S_RTX: begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else begin
                            if (!sda_f) begin
                                cnt  <= 4'd0;
                                txsh <= rv;
                                ptr  <= ptr + 8'd1;
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: sda_o <= (cnt == 4'd8) ? 1'b0 : 1'b1;
                    S_WRX:  sda_o <= (cnt == 4'd8) ? 1'b0 : 1'b1;
                    S_RTX: begin
                        if (cnt < 4'd8) begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                    default: sda_o <= 1'b1;
                endcase
            end
        end
    end

endmodule
