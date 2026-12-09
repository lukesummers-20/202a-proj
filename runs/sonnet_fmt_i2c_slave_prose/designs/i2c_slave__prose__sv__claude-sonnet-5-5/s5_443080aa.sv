module i2c_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            cnt  <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= s2;
                cnt  <= 3'd0;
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
        S_IGN   = 3'd0,
        S_RX    = 3'd1,
        S_BEND  = 3'd2,
        S_ACK   = 3'd3,
        S_TX    = 3'd4,
        S_RACK  = 3'd5,
        S_RACKW = 3'd6
    } state_t;

    typedef enum logic [1:0] {
        P_ADDR = 2'd0,
        P_PTR  = 2'd1,
        P_DATA = 2'd2
    } phase_t;

    state_t state;
    phase_t phase;

    logic scl_f, sda_f;
    logic scl_d, sda_d;
    logic scl_rise, scl_fall, start_c, stop_c;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [2:0] bitcnt;
    logic       rd;
    logic [7:0] rdata;
    logic [7:0] b;

    i2c_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & sda_d & ~sda_f;
    assign stop_c   = scl_f & ~sda_d & sda_f;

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

    assign b = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IGN;
            phase  <= P_ADDR;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            shift  <= 8'd0;
            bitcnt <= 3'd0;
            rd     <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state  <= S_RX;
                phase  <= P_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_RX: begin
                        if (scl_rise) begin
                            shift <= b;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (phase)
                                    P_ADDR: begin
                                        if (b[7:1] == 7'h3C) begin
                                            rd    <= b[0];
                                            phase <= P_PTR;
                                            state <= S_BEND;
                                        end else begin
                                            state <= S_IGN;
                                        end
                                    end
                                    P_PTR: begin
                                        ptr   <= b;
                                        phase <= P_DATA;
                                        state <= S_BEND;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= b;
                                            8'd1: reg1_o <= b;
                                            8'd2: reg2_o <= b;
                                            8'd3: reg3_o <= b;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_BEND;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    S_BEND: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (rd) begin
                                shift <= rdata;
                                sda_o <= rdata[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o  <= 1'b1;
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                state  <= S_RACK;
                            end else begin
                                shift  <= {shift[6:0], 1'b0};
                                sda_o  <= shift[6];
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    S_RACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= S_RACKW;
                            else        state <= S_IGN;
                        end
                    end
                    S_RACKW: begin
                        if (scl_fall) begin
                            shift  <= rdata;
                            sda_o  <= rdata[7];
                            bitcnt <= 3'd0;
                            state  <= S_TX;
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
