module i2c_input_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        s1 <= d;
        s2 <= s1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 1'b1;
            cnt <= 3'd0;
        end else if (s2 == q) begin
            cnt <= 3'd0;
        end else if (cnt == 3'd4) begin
            q   <= s2;
            cnt <= 3'd0;
        end else begin
            cnt <= cnt + 3'd1;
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
    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_ADDR = 2'd1,
        S_WR   = 2'd2,
        S_RD   = 2'd3
    } state_t;

    state_t      state;
    logic        scl_f, sda_f;
    logic        scl_p, sda_p;
    logic [3:0]  bitcnt;
    logic [7:0]  shreg;
    logic [7:0]  ptr;
    logic        wrfirst;
    logic [7:0]  r0, r1, r2, r3;
    logic        match;
    logic        ev_start, ev_stop, ev_rise, ev_fall;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    assign match = (shreg[7:1] == 7'h3C);

    i2c_input_filter u_scl_f (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_input_filter u_sda_f (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_comb begin
        ev_start = scl_f & scl_p & sda_p & ~sda_f;
        ev_stop  = scl_f & scl_p & ~sda_p & sda_f;
        ev_rise  = scl_f & ~scl_p;
        ev_fall  = ~scl_f & scl_p;
    end

    function automatic logic [7:0] rdval(input logic [7:0] p);
        case (p)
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
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            shreg   <= 8'h00;
            ptr     <= 8'h00;
            wrfirst <= 1'b0;
            r0      <= 8'h00;
            r1      <= 8'h00;
            r2      <= 8'h00;
            r3      <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (ev_start) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (ev_stop) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
            end else if (ev_rise) begin
                case (state)
                    S_IDLE: begin
                        // ignore everything until next START
                    end
                    S_ADDR: begin
                        if (bitcnt < 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                            if (match) begin
                                if (shreg[0]) begin
                                    state <= S_RD;
                                    shreg <= rdval(ptr);
                                end else begin
                                    state   <= S_WR;
                                    wrfirst <= 1'b1;
                                end
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                    S_WR: begin
                        if (bitcnt < 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                            if (wrfirst) begin
                                ptr     <= shreg;
                                wrfirst <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= shreg;
                                    8'd1: r1 <= shreg;
                                    8'd2: r2 <= shreg;
                                    8'd3: r3 <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                    S_RD: begin
                        if (bitcnt < 4'd8) begin
                            shreg  <= {shreg[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            bitcnt <= 4'd0;
                            if (!sda_f) begin
                                ptr  <= ptr + 8'd1;
                                shreg <= rdval(ptr + 8'd1);
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end else if (ev_fall) begin
                case (state)
                    S_IDLE: sda_o <= 1'b1;
                    S_ADDR: sda_o <= ((bitcnt == 4'd8) && match) ? 1'b0 : 1'b1;
                    S_WR:   sda_o <= (bitcnt == 4'd8) ? 1'b0 : 1'b1;
                    S_RD:   sda_o <= (bitcnt < 4'd8) ? shreg[7] : 1'b1;
                    default: sda_o <= 1'b1;
                endcase
            end
        end
    end
endmodule
