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
        S_IDLE,   // waiting for START (ignores bus)
        S_RX,     // receiving a byte from master
        S_ACKD,   // 8 bits received, drive ack at next scl fall
        S_ACKW,   // ack driven, wait for ack pulse end
        S_TX,     // sending a byte to master
        S_MACK,   // waiting for master ack/nack (rising edge)
        S_MACKF   // master acked, load next byte at scl fall
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic sclf, sdaf, sclp, sdap;
    logic [2:0] scl_cnt, sda_cnt;

    logic start_ev, stop_ev, rise_ev, fall_ev;

    logic [7:0] shreg;
    logic [3:0] cnt;
    logic       addr_phase;
    logic       is_ptr;
    logic       rw_q;
    logic [7:0] ptr;
    logic [7:0] rd_data;

    assign start_ev = sdap & ~sdaf & sclf;
    assign stop_ev  = ~sdap & sdaf & sclf;
    assign rise_ev  = ~sclp & sclf;
    assign fall_ev  = sclp & ~sclf;

    // Filter: a new level is accepted only after 5 consecutive differing samples
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sclf    <= 1'b1;
            sdaf    <= 1'b1;
            sclp    <= 1'b1;
            sdap    <= 1'b1;
            scl_cnt <= '0;
            sda_cnt <= '0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sclp   <= sclf;
            sdap   <= sdaf;

            if (scl_s2 == sclf) begin
                scl_cnt <= '0;
            end else if (scl_cnt == 3'd4) begin
                sclf    <= scl_s2;
                scl_cnt <= '0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sdaf) begin
                sda_cnt <= '0;
            end else if (sda_cnt == 3'd4) begin
                sdaf    <= sda_s2;
                sda_cnt <= '0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Register read mux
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

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            shreg      <= '0;
            cnt        <= '0;
            addr_phase <= 1'b0;
            is_ptr     <= 1'b0;
            rw_q       <= 1'b0;
            ptr        <= '0;
            reg0_o     <= '0;
            reg1_o     <= '0;
            reg2_o     <= '0;
            reg3_o     <= '0;
        end else if (start_ev) begin
            state      <= S_RX;
            cnt        <= '0;
            addr_phase <= 1'b1;
            is_ptr     <= 1'b0;
            sda_o      <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until START
                end

                S_RX: begin
                    if (rise_ev) begin
                        shreg <= {shreg[6:0], sdaf};
                        cnt   <= cnt + 4'd1;
                        if (cnt == 4'd7) state <= S_ACKD;
                    end
                end

                S_ACKD: begin
                    if (fall_ev) begin
                        if (addr_phase) begin
                            rw_q <= shreg[0];
                            if (shreg[7:1] != 7'h3C) begin
                                state <= S_IDLE;   // not acknowledged, ignore until START
                            end else begin
                                sda_o <= 1'b0;     // acknowledge
                                state <= S_ACKW;
                            end
                        end else begin
                            sda_o <= 1'b0;         // acknowledge data byte
                            state <= S_ACKW;
                        end
                    end
                end

                S_ACKW: begin
                    // register / pointer update during the ack pulse (scl high)
                    if (rise_ev && !addr_phase) begin
                        if (is_ptr) begin
                            ptr <= shreg;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end

                    if (fall_ev) begin
                        sda_o <= 1'b1;
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (rw_q) begin
                                // read transfer: send first byte
                                sda_o <= rd_data[7];
                                shreg <= {rd_data[6:0], 1'b0};
                                cnt   <= 4'd1;
                                state <= S_TX;
                            end else begin
                                is_ptr <= 1'b1;
                                cnt    <= '0;
                                state  <= S_RX;
                            end
                        end else begin
                            is_ptr <= 1'b0;
                            cnt    <= '0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (fall_ev) begin
                        if (cnt < 4'd8) begin
                            sda_o <= shreg[7];
                            shreg <= {shreg[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;         // release after last bit
                            ptr   <= ptr + 8'd1;
                            state <= S_MACK;
                        end
                    end
                end

                S_MACK: begin
                    if (rise_ev) begin
                        if (sdaf == 1'b0) state <= S_MACKF;  // master acknowledged
                        else              state <= S_IDLE;   // master nacked
                    end
                end

                S_MACKF: begin
                    if (fall_ev) begin
                        sda_o <= rd_data[7];
                        shreg <= {rd_data[6:0], 1'b0};
                        cnt   <= 4'd1;
                        state <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
