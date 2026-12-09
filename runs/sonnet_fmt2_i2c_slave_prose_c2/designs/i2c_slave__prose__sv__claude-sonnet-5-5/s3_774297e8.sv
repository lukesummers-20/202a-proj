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
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_PTR  = 3'd2,
        S_WR   = 3'd3,
        S_ACK  = 3'd4,
        S_TX   = 3'd5,
        S_MACK = 3'd6
    } state_t;

    state_t state, after;

    // input synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_c  <= 3'd0; sda_c  <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    logic rise, fall, start, stop;
    assign rise  = scl_f & ~scl_p;
    assign fall  = ~scl_f & scl_p;
    assign start = scl_f & sda_p & ~sda_f;
    assign stop  = scl_f & ~sda_p & sda_f;

    logic [7:0] ptr, shift, tx_sh;
    logic [3:0] cnt;
    logic       is_read, nack;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0: rdata = reg0_o;
            8'd1: rdata = reg1_o;
            8'd2: rdata = reg2_o;
            8'd3: rdata = reg3_o;
            8'd4: rdata = reg4_i;
            8'd5: rdata = reg5_i;
            8'd6: rdata = reg6_i;
            8'd7: rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            after   <= S_IDLE;
            sda_o   <= 1'b1;
            cnt     <= 4'd0;
            shift   <= 8'd0;
            tx_sh   <= 8'd0;
            ptr     <= 8'd0;
            is_read <= 1'b0;
            nack    <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            if (start) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_PTR, S_WR: begin
                        if (rise) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end else if (fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            case (state)
                                S_ADDR: begin
                                    if (shift[7:1] == 7'h3C) begin
                                        is_read <= shift[0];
                                        sda_o   <= 1'b0;
                                        state   <= S_ACK;
                                        after   <= shift[0] ? S_TX : S_PTR;
                                    end else begin
                                        sda_o <= 1'b1;
                                        state <= S_IDLE;
                                    end
                                end
                                S_PTR: begin
                                    ptr   <= shift;
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                    after <= S_WR;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: reg0_o <= shift;
                                        8'd1: reg1_o <= shift;
                                        8'd2: reg2_o <= shift;
                                        8'd3: reg3_o <= shift;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                    after <= S_WR;
                                end
                            endcase
                        end
                    end

                    S_ACK: begin
                        if (fall) begin
                            cnt <= 4'd0;
                            if (after == S_TX) begin
                                tx_sh <= rdata;
                                sda_o <= rdata[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= after;
                            end
                        end
                    end

                    S_TX: begin
                        if (rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                                cnt   <= 4'd0;
                            end else begin
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                sda_o <= tx_sh[6];
                            end
                        end
                    end

                    S_MACK: begin
                        if (rise) begin
                            nack <= sda_f;
                        end else if (fall) begin
                            cnt <= 4'd0;
                            if (nack) begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end else begin
                                tx_sh <= rdata;
                                sda_o <= rdata[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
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
