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
        S_IDLE  = 3'd0,  // ignoring bus until next START
        S_ADDR  = 3'd1,  // receiving address byte
        S_WPTR  = 3'd2,  // receiving first write-transfer byte (pointer)
        S_WDATA = 3'd3,  // receiving write data bytes
        S_RD    = 3'd4   // sending read data bytes
    } state_t;

    state_t          state;
    logic [7:0]      ptr;
    logic [3:0]      bit_cnt;
    logic [7:0]      shreg;
    logic [7:0]      rd_val;

    // Synchronizers
    logic scl_s1, scl_s2, scl_f, scl_fp;
    logic sda_s1, sda_s2, sda_f, sda_fp;
    logic [2:0] scl_cnt, sda_cnt;

    // Glitch filters: an input must differ from its filtered value for
    // 5 consecutive clk samples before the filtered value follows it.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_fp  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_fp  <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            scl_fp <= scl_f;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sda_fp <= sda_f;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Edge / condition detection on filtered signals
    logic scl_rise, scl_fall, start_c, stop_c;

    always_comb begin
        scl_rise = scl_f & ~scl_fp;
        scl_fall = ~scl_f & scl_fp;
        start_c  = ~sda_f & sda_fp & scl_f;
        stop_c   = sda_f & ~sda_fp & scl_f;
    end

    // Read data mux
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    logic addr_match;
    always_comb begin
        addr_match = (shreg[7:1] == 7'h3C);
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            bit_cnt <= 4'd0;
            shreg   <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_c) begin
            state   <= S_ADDR;
            bit_cnt <= 4'd0;
            sda_o   <= 1'b1;
        end else if (stop_c) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
        end else if (scl_rise && state != S_IDLE) begin
            if (bit_cnt < 4'd8) begin
                // Data bit sampled (for receive states; harmless otherwise)
                shreg   <= {shreg[6:0], sda_f};
                bit_cnt <= bit_cnt + 4'd1;
            end else begin
                // 9th clock pulse: acknowledge slot
                bit_cnt <= 4'd0;
                case (state)
                    S_ADDR: begin
                        if (addr_match)
                            state <= shreg[0] ? S_RD : S_WPTR;
                        else
                            state <= S_IDLE;
                    end
                    S_WPTR: begin
                        ptr   <= shreg;
                        state <= S_WDATA;
                    end
                    S_WDATA: begin
                        case (ptr[1:0])
                            2'd0: reg0_o <= shreg;
                            2'd1: reg1_o <= shreg;
                            2'd2: reg2_o <= shreg;
                            2'd3: reg3_o <= shreg;
                            default: ;
                        endcase
                        if (ptr < 8'd4) begin
                            // written register; pointer advances below
                        end
                        ptr <= ptr + 8'd1;
                    end
                    S_RD: begin
                        ptr <= ptr + 8'd1;
                        if (sda_f)
                            state <= S_IDLE;   // master NACK: stop sending
                    end
                    default: ;
                endcase
            end
        end else if (scl_fall && state != S_IDLE) begin
            if (bit_cnt < 4'd8) begin
                if (state == S_RD)
                    sda_o <= rd_val[3'd7 - bit_cnt[2:0]];
                else
                    sda_o <= 1'b1;
            end else begin
                case (state)
                    S_ADDR:          sda_o <= addr_match ? 1'b0 : 1'b1;
                    S_WPTR, S_WDATA: sda_o <= 1'b0;
                    default:         sda_o <= 1'b1;
                endcase
            end
        end
    end

endmodule
