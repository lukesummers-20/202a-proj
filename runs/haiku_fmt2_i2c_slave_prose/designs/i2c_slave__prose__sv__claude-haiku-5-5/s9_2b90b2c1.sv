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
        S_RECV = 3'd1,
        S_ACK  = 3'd2,
        S_READ = 3'd3,
        S_RACK = 3'd4
    } state_t;

    state_t state;

    // ---------------- Input synchronization and glitch filtering ----------------
    // An input change is accepted only after 5 consecutive clk samples differ
    // from the filtered value, so pulses of 4 cycles or fewer are ignored.
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_p   <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            scl_p <= scl_f;
            sda_p <= sda_f;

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

    logic scl_rise, scl_fall, start_ev, stop_ev;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = sda_p & ~sda_f & scl_f;
    assign stop_ev  = ~sda_p & sda_f & scl_f;

    // ---------------- Protocol state ----------------
    logic [7:0] shreg;
    logic [3:0] bitcnt;
    logic [7:0] ptr;
    logic       rw;          // direction of current transfer (1 = read)
    logic       addr_phase;  // next byte is the address byte
    logic       first;       // next data byte is the pointer byte
    logic       mack;        // master acknowledge sampled during read

    logic [7:0] rdata;       // register selected by pointer (read value)

    always_comb begin
        if (ptr[7:3] != 5'd0) begin
            rdata = 8'h00;
        end else begin
            case (ptr[2:0])
                3'd0:    rdata = reg0_o;
                3'd1:    rdata = reg1_o;
                3'd2:    rdata = reg2_o;
                3'd3:    rdata = reg3_o;
                3'd4:    rdata = reg4_i;
                3'd5:    rdata = reg5_i;
                3'd6:    rdata = reg6_i;
                default: rdata = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
            shreg      <= 8'h00;
            bitcnt     <= 4'd0;
            ptr        <= 8'h00;
            rw         <= 1'b0;
            addr_phase <= 1'b0;
            first      <= 1'b0;
            mack       <= 1'b1;
        end else if (start_ev) begin
            state      <= S_RECV;
            bitcnt     <= 4'd0;
            addr_phase <= 1'b1;
            first      <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until next START
                end

                S_RECV: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        bitcnt <= 4'd0;
                        if (addr_phase) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= shreg[0];
                                state <= S_ACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                            if (first) begin
                                ptr <= shreg;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= shreg;
                                        2'd1: reg1_o <= shreg;
                                        2'd2: reg2_o <= shreg;
                                        default: reg3_o <= shreg;
                                    endcase
                                end
                            end
                            first <= 1'b0;
                        end
                    end
                end

                S_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (rw) begin
                                sda_o  <= rdata[7];
                                shreg  <= {rdata[6:0], 1'b0};
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                                state  <= S_READ;
                            end else begin
                                first  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RECV;
                            end
                        end else begin
                            bitcnt <= 4'd0;
                            state  <= S_RECV;
                        end
                    end
                end

                S_READ: begin
                    if (scl_fall) begin
                        if (bitcnt < 4'd8) begin
                            sda_o  <= shreg[7];
                            shreg  <= {shreg[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RACK;
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        mack <= sda_f;
                    end else if (scl_fall) begin
                        if (!mack) begin
                            sda_o  <= rdata[7];
                            shreg  <= {rdata[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd1;
                            state  <= S_READ;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
