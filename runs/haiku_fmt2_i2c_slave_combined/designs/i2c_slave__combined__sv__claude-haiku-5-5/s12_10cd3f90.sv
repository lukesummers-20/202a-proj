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
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_ADDR_ACK2,
        S_RXB,
        S_RXB_ACK,
        S_RXB_ACK2,
        S_TXB,
        S_TXB_ACK,
        S_TXB_ACK2,
        S_TXB_MORE
    } state_t;

    state_t state;

    // ---------------- Input glitch filter ----------------
    // A level change is accepted only after 5 consecutive clk samples
    // differ from the filtered value, so pulses of 4 clk cycles or fewer
    // are ignored.
    logic       scl_s, sda_s;
    logic [2:0] scl_c, sda_c;
    logic       scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 1'b1;
            sda_s <= 1'b1;
            scl_c <= 3'd0;
            sda_c <= 3'd0;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            if (scl != scl_s) begin
                if (scl_c == 3'd4) begin
                    scl_s <= scl;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_i != sda_s) begin
                if (sda_c == 3'd4) begin
                    sda_s <= sda_i;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end

            scl_p <= scl_s;
            sda_p <= sda_s;
        end
    end

    // ---------------- Bus events ----------------
    logic rise, fall, start_ev, stop_ev;

    always_comb begin
        rise     = scl_s & ~scl_p;
        fall     = ~scl_s & scl_p;
        start_ev = scl_s & sda_p & ~sda_s;
        stop_ev  = scl_s & ~sda_p & sda_s;
    end

    // ---------------- Datapath helpers ----------------
    logic [7:0] shreg;
    logic [2:0] cnt;
    logic       rw;
    logic       first;
    logic [7:0] ptr;
    logic [7:0] rx_byte;
    logic [7:0] rd_next;

    always_comb begin
        rx_byte = {shreg[6:0], sda_s};
    end

    // Value of the register selected by the pointer (read side)
    always_comb begin
        case (ptr)
            8'd0:    rd_next = reg0_o;
            8'd1:    rd_next = reg1_o;
            8'd2:    rd_next = reg2_o;
            8'd3:    rd_next = reg3_o;
            8'd4:    rd_next = reg4_i;
            8'd5:    rd_next = reg5_i;
            8'd6:    rd_next = reg6_i;
            8'd7:    rd_next = reg7_i;
            default: rd_next = 8'h00;
        endcase
    end

    // ---------------- Main state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
            shreg <= 8'h00;
            cnt   <= 3'd0;
            rw    <= 1'b0;
            first <= 1'b0;
            ptr   <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until the next START
                end

                // Receive the address byte
                S_ADDR: begin
                    if (rise) begin
                        shreg <= rx_byte;
                        cnt   <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            if (rx_byte[7:1] == 7'h3C) begin
                                rw    <= rx_byte[0];
                                state <= S_ADDR_ACK;
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                end

                // Acknowledge the address byte
                S_ADDR_ACK: begin
                    if (fall) begin
                        sda_o <= 1'b0;
                        state <= S_ADDR_ACK2;
                    end
                end

                S_ADDR_ACK2: begin
                    if (fall) begin
                        cnt <= 3'd0;
                        if (rw) begin
                            // read transfer: send first bit of register at pointer
                            sda_o <= rd_next[7];
                            shreg <= {rd_next[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TXB;
                        end else begin
                            // write transfer: next byte is the pointer byte
                            sda_o <= 1'b1;
                            first <= 1'b1;
                            state <= S_RXB;
                        end
                    end
                end

                // Receive a data byte of a write transfer
                S_RXB: begin
                    if (rise) begin
                        shreg <= rx_byte;
                        cnt   <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            if (first) begin
                                ptr   <= rx_byte;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= rx_byte;
                                    8'd1: reg1_o <= rx_byte;
                                    8'd2: reg2_o <= rx_byte;
                                    8'd3: reg3_o <= rx_byte;
                                    default: ;
                                endcase
                            end
                            state <= S_RXB_ACK;
                        end
                    end
                end

                S_RXB_ACK: begin
                    if (fall) begin
                        sda_o <= 1'b0;
                        state <= S_RXB_ACK2;
                    end
                end

                S_RXB_ACK2: begin
                    if (fall) begin
                        sda_o <= 1'b1;
                        state <= S_RXB;
                    end
                end

                // Transmit a data byte of a read transfer
                S_TXB: begin
                    if (rise) begin
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            state <= S_TXB_ACK;
                        end
                    end else if (fall) begin
                        sda_o <= shreg[7];
                        shreg <= {shreg[6:0], 1'b0};
                    end
                end

                // Release the line after the last bit, then sample master's ACK
                S_TXB_ACK: begin
                    if (fall) begin
                        sda_o <= 1'b1;
                        state <= S_TXB_ACK2;
                    end
                end

                S_TXB_ACK2: begin
                    if (rise) begin
                        if (sda_s == 1'b0) begin
                            state <= S_TXB_MORE;   // master acknowledged
                        end else begin
                            state <= S_IDLE;       // master did not acknowledge
                        end
                    end
                end

                // Load the next byte to send
                S_TXB_MORE: begin
                    if (fall) begin
                        sda_o <= rd_next[7];
                        shreg <= {rd_next[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        cnt   <= 3'd0;
                        state <= S_TXB;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
