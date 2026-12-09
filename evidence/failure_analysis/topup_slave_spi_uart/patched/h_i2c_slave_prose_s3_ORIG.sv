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
        S_IDLE,    // waiting for START
        S_RX,      // receiving a byte from master
        S_RACK_D,  // we drive the acknowledge bit (wait for scl fall)
        S_RACK_H,  // acknowledge high phase (wait for scl rise)
        S_RACK_L,  // end of acknowledge low phase (wait for scl fall)
        S_TX,      // transmitting a byte to master
        S_TACK_L,  // wait for scl fall to release line after our byte
        S_TACK_H,  // wait for scl rise to sample master ack/nack
        S_IGN      // ignoring bus until next START
    } state_t;

    state_t      state;
    logic [7:0]  shreg;
    logic [2:0]  bitcnt;
    logic [7:0]  ptr;
    logic        addr_phase;
    logic        ptr_phase;

    // Synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_f, sda_f;
    logic scl_q, sda_q;

    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic match;

    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_ev = ~sda_f & sda_q & scl_f;
    assign stop_ev  = sda_f & ~sda_q & scl_f;
    assign match    = (shreg[7:1] == 7'h3C);

    function automatic logic [7:0] mem_read(input logic [7:0] p);
        case (p)
            8'd0:    mem_read = reg0_o;
            8'd1:    mem_read = reg1_o;
            8'd2:    mem_read = reg2_o;
            8'd3:    mem_read = reg3_o;
            8'd4:    mem_read = reg4_i;
            8'd5:    mem_read = reg5_i;
            8'd6:    mem_read = reg6_i;
            8'd7:    mem_read = reg7_i;
            default: mem_read = 8'h00;
        endcase
    endfunction

    // Input synchronization and glitch filtering (pulses <= 4 clk cycles ignored)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_cnt <= '0;
            sda_cnt <= '0;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= '0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= '0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= '0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= '0;
            end

            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            shreg      <= '0;
            bitcnt     <= '0;
            ptr        <= '0;
            addr_phase <= 1'b0;
            ptr_phase  <= 1'b0;
            reg0_o     <= '0;
            reg1_o     <= '0;
            reg2_o     <= '0;
            reg3_o     <= '0;
        end else if (start_ev) begin
            state      <= S_RX;
            bitcnt     <= '0;
            addr_phase <= 1'b1;
            ptr_phase  <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7)
                            state <= S_RACK_D;
                    end
                end

                S_RACK_D: begin
                    if (scl_fall) begin
                        // Acknowledge all bytes except an address that does not match
                        sda_o <= ~(addr_phase & ~match);
                        state <= S_RACK_H;
                    end
                end

                S_RACK_H: begin
                    if (scl_rise)
                        state <= S_RACK_L;
                end

                S_RACK_L: begin
                    if (scl_fall) begin
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (match) begin
                                if (shreg[0]) begin
                                    // Read transfer: send first data bit now
                                    shreg <= mem_read(ptr);
                                    sda_o <= mem_read(ptr)[7];
                                    state <= S_TX;
                                end else begin
                                    ptr_phase <= 1'b1;
                                    sda_o     <= 1'b1;
                                    state     <= S_RX;
                                end
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end else if (ptr_phase) begin
                            ptr       <= shreg;
                            ptr_phase <= 1'b0;
                            sda_o     <= 1'b1;
                            state     <= S_RX;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        sda_o <= shreg[7];
                    end else if (scl_rise) begin
                        shreg  <= {shreg[6:0], 1'b0};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7)
                            state <= S_TACK_L;
                    end
                end

                S_TACK_L: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_TACK_H;
                    end
                end

                S_TACK_H: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f == 1'b0) begin
                            shreg <= mem_read(ptr + 8'd1);
                            state <= S_TX;
                        end else begin
                            state <= S_IGN;
                        end
                    end
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
