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
        S_IDLE,   // waiting for START (ignores everything else)
        S_RX,     // receiving a byte (8 bits)
        S_ACKA,   // waiting for fall: drive acknowledge bit
        S_ACKB,   // waiting for rise: sample master acknowledge
        S_ACKC,   // waiting for fall: release / start next byte
        S_TX      // transmitting a byte (8 bits)
    } state_t;

    // Glitch filter: a level change is accepted only after 5 identical samples
    logic [4:0] scl_sr, sda_sr;
    logic       scl_f, sda_f;
    logic       scl_p, sda_p;

    // Event pulses (one clk cycle wide)
    logic       start_ev, stop_ev, scl_rise, scl_fall;

    state_t     state, nxt;
    logic [2:0] bitcnt;
    logic [7:0] shreg, txsh, ptr;
    logic [7:0] r0, r1, r2, r3;
    logic       addr_ph, wrfirst, sending, ack_bit;
    logic [7:0] rxb;
    logic [7:0] rd_byte;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    assign rxb       = {shreg[6:0], sda_f};
    assign scl_rise  = scl_f & ~scl_p;
    assign scl_fall  = ~scl_f & scl_p;
    assign start_ev  = sda_p & ~sda_f & scl_f;
    assign stop_ev   = ~sda_p & sda_f & scl_f;

    // Input filtering and edge history
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sr <= 5'h1F;
            sda_sr <= 5'h1F;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
        end else begin
            scl_sr <= {scl_sr[3:0], scl};
            sda_sr <= {sda_sr[3:0], sda_i};
            if (scl_sr == 5'h1F)      scl_f <= 1'b1;
            else if (scl_sr == 5'h00) scl_f <= 1'b0;
            if (sda_sr == 5'h1F)      sda_f <= 1'b1;
            else if (sda_sr == 5'h00) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // Register read mux selected by pointer
    always_comb begin
        if (ptr[7:3] != 5'd0) begin
            rd_byte = 8'h00;
        end else begin
            case (ptr[2:0])
                3'd0: rd_byte = r0;
                3'd1: rd_byte = r1;
                3'd2: rd_byte = r2;
                3'd3: rd_byte = r3;
                3'd4: rd_byte = reg4_i;
                3'd5: rd_byte = reg5_i;
                3'd6: rd_byte = reg6_i;
                default: rd_byte = reg7_i;
            endcase
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            nxt     <= S_IDLE;
            sda_o   <= 1'b1;
            bitcnt  <= 3'd0;
            shreg   <= 8'h00;
            txsh    <= 8'h00;
            ptr     <= 8'h00;
            r0      <= 8'h00;
            r1      <= 8'h00;
            r2      <= 8'h00;
            r3      <= 8'h00;
            addr_ph <= 1'b1;
            wrfirst <= 1'b0;
            sending <= 1'b0;
            ack_bit <= 1'b1;
        end else if (start_ev) begin
            state   <= S_RX;
            bitcnt  <= 3'd0;
            addr_ph <= 1'b1;
            sending <= 1'b0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            sending <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    // nothing: wait for START
                end

                S_RX: begin
                    if (scl_rise) begin
                        shreg  <= rxb;
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            state <= S_ACKA;
                            if (addr_ph) begin
                                addr_ph <= 1'b0;
                                if (rxb[7:1] == 7'h3C) begin
                                    ack_bit <= 1'b0;
                                    wrfirst <= 1'b1;
                                    nxt     <= rxb[0] ? S_TX : S_RX;
                                end else begin
                                    ack_bit <= 1'b1;
                                    nxt     <= S_IDLE;
                                end
                            end else begin
                                ack_bit <= 1'b0;
                                nxt     <= S_RX;
                                if (wrfirst) begin
                                    ptr     <= rxb;
                                    wrfirst <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: r0 <= rxb;
                                            2'd1: r1 <= rxb;
                                            2'd2: r2 <= rxb;
                                            default: r3 <= rxb;
                                        endcase
                                    end
                                end
                            end
                        end
                    end
                end

                S_ACKA: begin
                    if (scl_fall) begin
                        sda_o <= ack_bit;
                        state <= S_ACKB;
                    end
                end

                S_ACKB: begin
                    if (scl_rise) begin
                        if (sending && sda_f)
                            nxt <= S_IDLE;   // master did not acknowledge read byte
                        state <= S_ACKC;
                    end
                end

                S_ACKC: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (nxt == S_TX) begin
                            txsh    <= rd_byte;
                            ptr     <= ptr + 8'd1;
                            sda_o   <= rd_byte[7];
                            sending <= 1'b1;
                            state   <= S_TX;
                        end else begin
                            sda_o   <= 1'b1;
                            sending <= 1'b0;
                            state   <= nxt;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        txsh   <= {txsh[6:0], 1'b0};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            state   <= S_ACKA;
                            ack_bit <= 1'b1;
                            nxt     <= S_TX;
                        end
                    end else if (scl_fall) begin
                        sda_o <= txsh[7];
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
