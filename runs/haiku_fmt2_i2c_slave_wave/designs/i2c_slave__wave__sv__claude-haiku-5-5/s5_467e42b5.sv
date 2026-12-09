module i2c_glitch (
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

    typedef enum logic [2:0] {
        PH_IDLE,
        PH_ADDR,
        PH_ADDR_ACK,
        PH_WRITE,
        PH_WRITE_ACK,
        PH_READ,
        PH_READ_ACK
    } phase_t;

    phase_t     phase;
    logic [2:0] bitcnt;
    logic [7:0] shreg;
    logic       am;      // address matched
    logic       rw;      // direction bit of address byte (1 = read)
    logic       first;   // first byte after address in a write transfer
    logic [7:0] ptr;     // register pointer
    logic [7:0] rdbyte;  // byte being transmitted
    logic [7:0] rd_data; // register selected by pointer

    logic scl_f, sda_f;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    i2c_glitch u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_ev = scl_f & sda_q & ~sda_f;
    assign stop_ev  = scl_f & ~sda_q & sda_f;

    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            phase  <= PH_IDLE;
            bitcnt <= 3'd0;
            shreg  <= 8'd0;
            am     <= 1'b0;
            rw     <= 1'b0;
            first  <= 1'b0;
            ptr    <= 8'd0;
            rdbyte <= 8'd0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            phase  <= PH_ADDR;
            bitcnt <= 3'd0;
            first  <= 1'b1;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            phase  <= PH_IDLE;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else begin
            // Rising edge of scl: sample the data line / advance state
            if (scl_rise) begin
                case (phase)
                    PH_ADDR: begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 3'd7) begin
                            phase  <= PH_ADDR_ACK;
                            bitcnt <= 3'd0;
                            am     <= ({shreg[6:0], sda_f} [7:1] == 7'h3C);
                            rw     <= sda_f;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end

                    PH_ADDR_ACK: begin
                        bitcnt <= 3'd0;
                        if (am)
                            phase <= rw ? PH_READ : PH_WRITE;
                        else
                            phase <= PH_IDLE;
                    end

                    PH_WRITE: begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 3'd7) begin
                            phase  <= PH_WRITE_ACK;
                            bitcnt <= 3'd0;
                            if (first) begin
                                ptr   <= {shreg[6:0], sda_f};
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= {shreg[6:0], sda_f};
                                    8'd1: reg1_o <= {shreg[6:0], sda_f};
                                    8'd2: reg2_o <= {shreg[6:0], sda_f};
                                    8'd3: reg3_o <= {shreg[6:0], sda_f};
                                    default: ;
                                endcase
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end

                    PH_WRITE_ACK: begin
                        phase  <= PH_WRITE;
                        bitcnt <= 3'd0;
                    end

                    PH_READ: begin
                        if (bitcnt == 3'd7) begin
                            phase  <= PH_READ_ACK;
                            bitcnt <= 3'd0;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end

                    PH_READ_ACK: begin
                        bitcnt <= 3'd0;
                        ptr    <= ptr + 8'd1;
                        if (sda_f == 1'b0)
                            phase <= PH_READ;
                        else
                            phase <= PH_IDLE;
                    end

                    default: ;
                endcase
            end

            // Falling edge of scl: drive the data line
            if (scl_fall) begin
                case (phase)
                    PH_ADDR_ACK: sda_o <= ~am;
                    PH_WRITE_ACK: sda_o <= 1'b0;
                    PH_READ: begin
                        if (bitcnt == 3'd0) begin
                            rdbyte <= rd_data;
                            sda_o  <= rd_data[7];
                        end else begin
                            sda_o <= rdbyte[~bitcnt];
                        end
                    end
                    default: sda_o <= 1'b1;
                endcase
            end
        end
    end

endmodule
