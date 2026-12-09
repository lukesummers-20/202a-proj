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
        ST_IDLE,   // not in a transfer addressed to us; waiting for START
        ST_RX,     // receiving a byte from the master
        ST_ACKW,   // 8 bits received; waiting for falling edge to drive ACK/NACK
        ST_ACKH,   // ACK being driven; waiting for falling edge to release
        ST_TX,     // transmitting a byte to the master
        ST_TACK    // byte sent; released, sampling master's ACK/NACK
    } state_t;

    state_t st;

    // ---------------- Input synchronization and glitch filter ----------------
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
            sda_p   <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            scl_p <= scl_f;

            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
            sda_p <= sda_f;
        end
    end

    // ---------------- Event detection ----------------
    logic scl_rise, scl_fall, start_ev, stop_ev;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = scl_f & sda_p & ~sda_f;
        stop_ev  = scl_f & ~sda_p & sda_f;
    end

    // ---------------- Registers and protocol state ----------------
    logic [7:0] r0, r1, r2, r3;
    logic [7:0] ptr;
    logic [7:0] shreg, txs;
    logic [2:0] bitcnt;
    logic       isaddr, rw, firstb, ackm;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    function automatic logic [7:0] rd(input logic [7:0] a);
        case (a)
            8'd0:    rd = r0;
            8'd1:    rd = r1;
            8'd2:    rd = r2;
            8'd3:    rd = r3;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            st     <= ST_IDLE;
            sda_o  <= 1'b1;
            r0     <= 8'h00;
            r1     <= 8'h00;
            r2     <= 8'h00;
            r3     <= 8'h00;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txs    <= 8'h00;
            bitcnt <= 3'd0;
            isaddr <= 1'b0;
            rw     <= 1'b0;
            firstb <= 1'b0;
            ackm   <= 1'b0;
        end else if (start_ev) begin
            st     <= ST_RX;
            bitcnt <= 3'd0;
            isaddr <= 1'b1;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            st     <= ST_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (st)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                ST_RX: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            st <= ST_ACKW;
                        end
                    end
                end

                ST_ACKW: begin
                    if (scl_fall) begin
                        if (isaddr) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= shreg[0];
                                st    <= ST_ACKH;
                            end else begin
                                sda_o <= 1'b1;
                                st    <= ST_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            st    <= ST_ACKH;
                            if (firstb) begin
                                ptr    <= shreg;
                                firstb <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= shreg;
                                    8'd1: r1 <= shreg;
                                    8'd2: r2 <= shreg;
                                    8'd3: r3 <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                ST_ACKH: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (isaddr) begin
                            isaddr <= 1'b0;
                            if (rw) begin
                                txs    <= rd(ptr);
                                sda_o  <= rd(ptr)[7];
                                bitcnt <= 3'd0;
                                st     <= ST_TX;
                            end else begin
                                firstb <= 1'b1;
                                bitcnt <= 3'd0;
                                st     <= ST_RX;
                            end
                        end else begin
                            bitcnt <= 3'd0;
                            st     <= ST_RX;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            st    <= ST_TACK;
                        end else begin
                            txs    <= txs << 1;
                            sda_o  <= txs[6];
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                ST_TACK: begin
                    if (scl_rise) begin
                        ackm <= ~sda_f;
                    end else if (scl_fall) begin
                        ptr <= ptr + 8'd1;
                        if (ackm) begin
                            sda_o <= 1'b1;
                            st    <= ST_IDLE;
                        end else begin
                            txs    <= rd(ptr + 8'd1);
                            sda_o  <= rd(ptr + 8'd1)[7];
                            bitcnt <= 3'd0;
                            st     <= ST_TX;
                        end
                    end
                end

                default: begin
                    st    <= ST_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
