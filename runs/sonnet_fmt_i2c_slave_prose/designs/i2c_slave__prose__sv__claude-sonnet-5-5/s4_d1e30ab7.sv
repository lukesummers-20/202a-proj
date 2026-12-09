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
        S_WPTR  = 3'd2,
        S_WDATA = 3'd3,
        S_RD    = 3'd4
    } state_t;

    state_t state;

    // synchronizers and glitch filters (need 5 equal consecutive samples)
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [3:0] scl_h, sda_h;
    logic scl_f, scl_p, sda_f, sda_p;

    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] ptr;
    logic       rw;

    logic [7:0] rxbyte;
    logic [7:0] txbyte;

    logic scl_rise, scl_fall, start_c, stop_c;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    assign rxbyte = {shift[6:0], sda_f};

    always_comb begin
        txbyte = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: txbyte = reg0_o;
                3'd1: txbyte = reg1_o;
                3'd2: txbyte = reg2_o;
                3'd3: txbyte = reg3_o;
                3'd4: txbyte = reg4_i;
                3'd5: txbyte = reg5_i;
                3'd6: txbyte = reg6_i;
                default: txbyte = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_h  <= 4'hF; sda_h <= 4'hF;
            scl_f  <= 1'b1; scl_p <= 1'b1;
            sda_f  <= 1'b1; sda_p <= 1'b1;
            state  <= S_IDLE;
            bitcnt <= 4'd0;
            shift  <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            // input conditioning
            scl_s1 <= scl;      scl_s2 <= scl_s1;
            sda_s1 <= sda_i;    sda_s2 <= sda_s1;
            scl_h  <= {scl_h[2:0], scl_s2};
            sda_h  <= {sda_h[2:0], sda_s2};
            scl_p  <= scl_f;
            sda_p  <= sda_f;
            if ({scl_s2, scl_h} == 5'b11111)      scl_f <= 1'b1;
            else if ({scl_s2, scl_h} == 5'b00000) scl_f <= 1'b0;
            if ({sda_s2, sda_h} == 5'b11111)      sda_f <= 1'b1;
            else if ({sda_s2, sda_h} == 5'b00000) sda_f <= 1'b0;

            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (bitcnt < 4'd8) begin
                            shift  <= rxbyte;
                            bitcnt <= bitcnt + 4'd1;
                            if (bitcnt == 4'd7) begin
                                if (state == S_ADDR) begin
                                    if (rxbyte[7:1] == 7'h3C) begin
                                        rw <= rxbyte[0];
                                    end else begin
                                        state <= S_IDLE;
                                    end
                                end else if (state == S_WPTR) begin
                                    ptr <= rxbyte;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rxbyte;
                                        8'd1: reg1_o <= rxbyte;
                                        8'd2: reg2_o <= rxbyte;
                                        8'd3: reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                    S_RD: begin
                        if (bitcnt == 4'd9) begin
                            if (!sda_f) bitcnt <= 4'd10;
                            else        state  <= S_IDLE;
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (bitcnt == 4'd8) begin
                            sda_o  <= 1'b0;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd9) begin
                            if (state == S_ADDR) begin
                                if (rw) begin
                                    state  <= S_RD;
                                    sda_o  <= txbyte[7];
                                    bitcnt <= 4'd1;
                                end else begin
                                    state  <= S_WPTR;
                                    sda_o  <= 1'b1;
                                    bitcnt <= 4'd0;
                                end
                            end else if (state == S_WPTR) begin
                                state  <= S_WDATA;
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                            end
                        end
                    end
                    S_RD: begin
                        if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                            sda_o  <= txbyte[3'd7 - bitcnt[2:0]];
                            bitcnt <= bitcnt + 4'd1;
                        end else if (bitcnt == 4'd8) begin
                            sda_o  <= 1'b1;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd10) begin
                            sda_o  <= txbyte[7];
                            bitcnt <= 4'd1;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
