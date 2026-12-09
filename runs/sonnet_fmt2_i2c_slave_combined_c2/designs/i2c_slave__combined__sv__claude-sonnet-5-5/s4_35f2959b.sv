module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= din;
            s2   <= din;
            dout <= din;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd5) begin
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

    typedef enum logic [3:0] {
        IDLE, ADDR, RX, A_WAIT, A_DRV, TX, TX_LAST, RACK, RACK_DONE
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= scl;
            sda_p <= sda_i;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start, stop;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start    = scl_f & scl_p & sda_p & ~sda_f;
    assign stop     = scl_f & scl_p & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [2:0] bitcnt;
    logic       rd;
    logic       first;

    logic [7:0] rxbyte;
    assign rxbyte = {shift[6:0], sda_f};

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            shift  <= 8'h00;
            tx     <= 8'h00;
            bitcnt <= 3'd0;
            rd     <= 1'b0;
            first  <= 1'b0;
        end else begin
            if (start) begin
                state  <= ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        sda_o <= 1'b1;
                    end
                    ADDR: begin
                        if (scl_rise) begin
                            shift <= rxbyte;
                            if (bitcnt == 3'd7) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    state <= A_WAIT;
                                    rd    <= rxbyte[0];
                                    first <= 1'b1;
                                end else begin
                                    state <= IDLE;
                                end
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    RX: begin
                        if (scl_rise) begin
                            shift <= rxbyte;
                            if (bitcnt == 3'd7) begin
                                state <= A_WAIT;
                                if (first) begin
                                    ptr   <= rxbyte;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0:    reg0_o <= rxbyte;
                                        8'd1:    reg1_o <= rxbyte;
                                        8'd2:    reg2_o <= rxbyte;
                                        8'd3:    reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                end
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    A_WAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= A_DRV;
                        end
                    end
                    A_DRV: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (rd) begin
                                sda_o <= rdval[7];
                                tx    <= {rdval[6:0], 1'b0};
                                state <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= RX;
                            end
                        end
                    end
                    TX: begin
                        if (scl_rise) begin
                            if (bitcnt == 3'd7) begin
                                ptr   <= ptr + 8'd1;
                                state <= TX_LAST;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end else if (scl_fall) begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                        end
                    end
                    TX_LAST: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= RACK;
                        end
                    end
                    RACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= RACK_DONE;
                            else        state <= IDLE;
                        end
                    end
                    RACK_DONE: begin
                        if (scl_fall) begin
                            sda_o  <= rdval[7];
                            tx     <= {rdval[6:0], 1'b0};
                            bitcnt <= 3'd0;
                            state  <= TX;
                        end
                    end
                    default: begin
                        state <= IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
