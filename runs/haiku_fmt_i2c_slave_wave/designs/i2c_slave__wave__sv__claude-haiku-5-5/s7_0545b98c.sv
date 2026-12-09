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

    // ------------------------------------------------------------------
    // Glitch filters: a level must persist for 5 consecutive clk cycles
    // before it is accepted (pulses of 4 cycles or fewer are ignored).
    // ------------------------------------------------------------------
    logic       scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
        end else if (scl != scl_f) begin
            if (scl_cnt == 3'd4) begin
                scl_f   <= scl;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
        end else begin
            scl_cnt <= 3'd0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
        end else if (sda_i != sda_f) begin
            if (sda_cnt == 3'd4) begin
                sda_f   <= sda_i;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end else begin
            sda_cnt <= 3'd0;
        end
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
    end

    // ------------------------------------------------------------------
    // Event detection on filtered lines
    // ------------------------------------------------------------------
    logic s_rise, s_fall, start_ev, stop_ev;

    always_comb begin
        s_rise   = scl_f & ~scl_p;
        s_fall   = ~scl_f & scl_p;
        start_ev = scl_f & scl_p & sda_p & ~sda_f;
        stop_ev  = scl_f & scl_p & ~sda_p & sda_f;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,  // not addressed / waiting for START
        ST_RXB,   // receiving 8 bits from master
        ST_RXA1,  // device ACK: drive low on falling edge
        ST_RXA2,  // device ACK: release on following falling edge
        ST_TXB,   // transmitting 8 bits to master
        ST_TXA1,  // master ACK phase: release on falling edge
        ST_TXA2   // master ACK phase: sample on rising edge
    } state_t;

    state_t     st;
    logic [2:0] cnt;
    logic [7:0] sh;       // receive shift register
    logic [7:0] txsh;     // transmit shift register
    logic       isaddr;   // next received byte is the address byte
    logic       txnext;   // after address ACK, start transmitting
    logic       gotptr;   // pointer byte already received in this write transfer
    logic [7:0] ptr;      // register pointer

    logic [7:0] rxb;      // complete byte when the 8th bit is sampled
    logic [7:0] rv;       // register value selected by pointer (read path)

    always_comb begin
        rxb = {sh[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rv = reg0_o;
            8'd1:    rv = reg1_o;
            8'd2:    rv = reg2_o;
            8'd3:    rv = reg3_o;
            8'd4:    rv = reg4_i;
            8'd5:    rv = reg5_i;
            8'd6:    rv = reg6_i;
            8'd7:    rv = reg7_i;
            default: rv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st      <= ST_IDLE;
            sda_o   <= 1'b1;
            cnt     <= 3'd0;
            sh      <= 8'd0;
            txsh    <= 8'd0;
            isaddr  <= 1'b0;
            txnext  <= 1'b0;
            gotptr  <= 1'b0;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_ev) begin
            st     <= ST_RXB;
            cnt    <= 3'd0;
            isaddr <= 1'b1;
        end else if (stop_ev) begin
            st <= ST_IDLE;
        end else begin
            case (st)
                ST_IDLE: begin
                    // ignore everything until the next START
                end

                ST_RXB: begin
                    if (s_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            cnt    <= 3'd0;
                            isaddr <= 1'b0;
                            if (isaddr) begin
                                if (rxb[7:1] == 7'h3C) begin
                                    st     <= ST_RXA1;
                                    txnext <= rxb[0];
                                    if (!rxb[0]) gotptr <= 1'b0;
                                end else begin
                                    st <= ST_IDLE;
                                end
                            end else begin
                                st     <= ST_RXA1;
                                txnext <= 1'b0;
                                if (!gotptr) begin
                                    ptr    <= rxb;
                                    gotptr <= 1'b1;
                                end else begin
                                    if (ptr == 8'd0) reg0_o <= rxb;
                                    else if (ptr == 8'd1) reg1_o <= rxb;
                                    else if (ptr == 8'd2) reg2_o <= rxb;
                                    else if (ptr == 8'd3) reg3_o <= rxb;
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                end

                ST_RXA1: begin
                    if (s_fall) begin
                        sda_o <= 1'b0;   // acknowledge
                        st    <= ST_RXA2;
                    end
                end

                ST_RXA2: begin
                    if (s_fall) begin
                        cnt <= 3'd0;
                        if (txnext) begin
                            sda_o  <= rv[7];
                            txsh   <= {rv[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            txnext <= 1'b0;
                            st     <= ST_TXB;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= ST_RXB;
                        end
                    end
                end

                ST_TXB: begin
                    if (s_rise) begin
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            st  <= ST_TXA1;
                        end
                    end else if (s_fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end

                ST_TXA1: begin
                    if (s_fall) begin
                        sda_o <= 1'b1;   // release for master ACK
                        st    <= ST_TXA2;
                    end
                end

                ST_TXA2: begin
                    if (s_rise) begin
                        if (!sda_f) begin
                            // master acknowledged: send next byte
                            txsh <= rv;
                            ptr  <= ptr + 8'd1;
                            cnt  <= 3'd0;
                            st   <= ST_TXB;
                        end else begin
                            // master did not acknowledge: end of read
                            st <= ST_IDLE;
                        end
                    end
                end

                default: st <= ST_IDLE;
            endcase
        end
    end

endmodule
