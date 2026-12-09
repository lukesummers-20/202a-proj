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
        S_RXBYTE,
        S_ACKOUT,
        S_ACKWAIT,
        S_ACKREL,
        S_TXBYTE,
        S_TXLAST,
        S_TXACKWAIT,
        S_TXACKEND
    } state_t;

    state_t state;

    // Input synchronisation and glitch filtering (pulses of <=4 clk cycles ignored)
    logic scl_s, sda_s;          // synchronised raw inputs
    logic scl_f, sda_f;          // filtered inputs
    logic scl_p, sda_p;          // previous filtered inputs
    logic [2:0] scl_cnt, sda_cnt;

    // Edge / condition events
    logic start_ev, stop_ev, rise, fall;

    // Protocol state
    logic [3:0] bitcnt;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       addr_ph;
    logic       first;
    logic       rw_q;
    logic       nack_q;
    logic [7:0] rxbyte;
    logic [7:0] rd_data;

    assign rxbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s   <= 1'b1;
            sda_s   <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= '0;
            sda_cnt <= '0;
        end else begin
            scl_s <= scl;
            sda_s <= sda_i;
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (scl_s != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s;
                    scl_cnt <= '0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= '0;
            end

            if (sda_s != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s;
                    sda_cnt <= '0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= '0;
            end
        end
    end

    always_comb begin
        start_ev = scl_f & scl_p & sda_p & ~sda_f;
        stop_ev  = scl_f & scl_p & ~sda_p & sda_f;
        rise     = scl_f & ~scl_p;
        fall     = ~scl_f & scl_p;
    end

    // Read data multiplexer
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

    // Main protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= '0;
            reg0_o  <= '0;
            reg1_o  <= '0;
            reg2_o  <= '0;
            reg3_o  <= '0;
            bitcnt  <= '0;
            sh      <= '0;
            txsh    <= '0;
            addr_ph <= 1'b0;
            first   <= 1'b0;
            rw_q    <= 1'b0;
            nack_q  <= 1'b0;
        end else if (start_ev) begin
            state   <= S_RXBYTE;
            addr_ph <= 1'b1;
            first   <= 1'b1;
            bitcnt  <= '0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until the next START
                end

                S_RXBYTE: begin
                    if (rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (bitcnt == 4'd7) begin
                            bitcnt <= '0;
                            if (addr_ph) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    rw_q    <= rxbyte[0];
                                    addr_ph <= 1'b0;
                                    state   <= S_ACKOUT;
                                end else begin
                                    state   <= S_IDLE;
                                end
                            end else begin
                                if (first) begin
                                    ptr   <= rxbyte;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rxbyte;
                                        8'd1: reg1_o <= rxbyte;
                                        8'd2: reg2_o <= rxbyte;
                                        8'd3: reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                state <= S_ACKOUT;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_ACKOUT: begin
                    if (fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACKWAIT;
                    end
                end

                S_ACKWAIT: begin
                    if (rise) begin
                        state <= S_ACKREL;
                    end
                end

                S_ACKREL: begin
                    if (fall) begin
                        bitcnt <= '0;
                        if (rw_q) begin
                            sda_o <= rd_data[7];
                            txsh  <= {rd_data[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TXBYTE;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RXBYTE;
                        end
                    end
                end

                S_TXBYTE: begin
                    if (rise) begin
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            state <= S_TXLAST;
                        end
                    end else if (fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end

                S_TXLAST: begin
                    if (fall) begin
                        sda_o <= 1'b1;
                        state <= S_TXACKWAIT;
                    end
                end

                S_TXACKWAIT: begin
                    if (rise) begin
                        nack_q <= sda_f;
                        state  <= S_TXACKEND;
                    end
                end

                S_TXACKEND: begin
                    if (fall) begin
                        if (!nack_q) begin
                            bitcnt <= '0;
                            sda_o  <= rd_data[7];
                            txsh   <= {rd_data[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            state  <= S_TXBYTE;
                        end else begin
                            sda_o  <= 1'b1;
                            state  <= S_IDLE;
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

endmodule
