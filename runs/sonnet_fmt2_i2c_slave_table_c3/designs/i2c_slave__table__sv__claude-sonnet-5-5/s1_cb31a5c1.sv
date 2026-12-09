module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            if (d == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= d;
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

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_PTR   = 3'd2,
        S_WDATA = 3'd3,
        S_ARACK = 3'd4,
        S_READ  = 3'd5
    } state_t;

    state_t state;

    // synchronizers
    logic scl_m, scl_s, sda_m, sda_s;
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m <= 1'b1;
            scl_s <= 1'b1;
            sda_m <= 1'b1;
            sda_s <= 1'b1;
        end else begin
            scl_m <= scl;
            scl_s <= scl_m;
            sda_m <= sda_i;
            sda_s <= sda_m;
        end
    end

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl_s), .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_s), .q(sda_f));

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
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] shr;
    logic [7:0] txbyte;
    logic [3:0] cnt;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = regs[0];
            8'd1:    rdval = regs[1];
            8'd2:    rdval = regs[2];
            8'd3:    rdval = regs[3];
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] rxbyte;
    logic [2:0] bidx;
    always_comb begin
        rxbyte = {shr[6:0], sda_f};
        bidx   = 3'd7 - cnt[2:0];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            shr    <= 8'd0;
            txbyte <= 8'd0;
        end else if (start_c) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
        end else if (stop_c) begin
            state <= S_IDLE;
            cnt   <= 4'd0;
        end else if (scl_rise) begin
            case (state)
                S_ADDR, S_PTR, S_WDATA: begin
                    if (cnt < 4'd7) begin
                        shr <= {shr[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (cnt == 4'd7) begin
                        cnt <= 4'd8;
                        case (state)
                            S_ADDR: begin
                                if (rxbyte[7:1] == 7'h3C)
                                    state <= rxbyte[0] ? S_ARACK : S_PTR;
                                else
                                    state <= S_IDLE;
                            end
                            S_PTR: begin
                                ptr   <= rxbyte;
                                state <= S_WDATA;
                            end
                            default: begin
                                if (ptr < 8'd4)
                                    regs[ptr[1:0]] <= rxbyte;
                                ptr <= ptr + 8'd1;
                            end
                        endcase
                    end else begin
                        cnt <= 4'd9;
                    end
                end
                S_ARACK: begin
                    cnt <= 4'd9;
                end
                S_READ: begin
                    if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        if (sda_f) state <= S_IDLE;
                    end else if (cnt < 4'd8) begin
                        cnt <= cnt + 4'd1;
                    end
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                S_IDLE, S_ADDR: begin
                    sda_o <= 1'b1;
                end
                S_PTR, S_WDATA: begin
                    if (cnt == 4'd8) begin
                        sda_o <= 1'b0;
                    end else if (cnt == 4'd9) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                    end else begin
                        sda_o <= 1'b1;
                    end
                end
                S_ARACK: begin
                    if (cnt == 4'd8) begin
                        sda_o <= 1'b0;
                    end else if (cnt == 4'd9) begin
                        txbyte <= rdval;
                        sda_o  <= rdval[7];
                        ptr    <= ptr + 8'd1;
                        cnt    <= 4'd0;
                        state  <= S_READ;
                    end else begin
                        sda_o <= 1'b1;
                    end
                end
                S_READ: begin
                    if (cnt == 4'd9) begin
                        txbyte <= rdval;
                        sda_o  <= rdval[7];
                        ptr    <= ptr + 8'd1;
                        cnt    <= 4'd0;
                    end else if (cnt == 4'd8) begin
                        sda_o <= 1'b1;
                    end else if (cnt != 4'd0) begin
                        sda_o <= txbyte[bidx];
                    end
                end
                default: sda_o <= 1'b1;
            endcase
        end
    end

endmodule
