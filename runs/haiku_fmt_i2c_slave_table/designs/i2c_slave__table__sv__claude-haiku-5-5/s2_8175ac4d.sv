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
        S_IGN    = 3'd0,  // ignore bus until START
        S_RXADDR = 3'd1,  // receiving address byte
        S_RXPTR  = 3'd2,  // receiving pointer byte (write transfer, first byte)
        S_RXDATA = 3'd3,  // receiving data byte (write transfer)
        S_ACK    = 3'd4,  // driving acknowledge bit
        S_ACKEND = 3'd5,  // end of acknowledge slot, decide next action
        S_TX     = 3'd6,  // transmitting read data bits
        S_TXACK  = 3'd7   // sampling master acknowledge after transmitted byte
    } state_t;

    // ---------------- input synchronisation and glitch filter ----------------
    logic scl_m, scl_s, sda_m, sda_s;
    logic scl_f, sda_f;
    logic scl_prev, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m    <= 1'b1;
            scl_s    <= 1'b1;
            sda_m    <= 1'b1;
            sda_s    <= 1'b1;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            scl_m    <= scl;
            scl_s    <= scl_m;
            sda_m    <= sda_i;
            sda_s    <= sda_m;
            scl_prev <= scl_f;
            sda_prev <= sda_f;

            // filtered value changes only after 5 consecutive differing samples
            if (scl_s != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // ---------------- event detection ----------------
    logic start_ev, stop_ev, rise_ev, fall_ev;
    logic [7:0] nb;

    always_comb begin
        start_ev = sda_prev & ~sda_f & scl_f;
        stop_ev  = ~sda_prev & sda_f & scl_f;
        rise_ev  = scl_f & ~scl_prev;
        fall_ev  = ~scl_f & scl_prev;
        nb       = {shreg_q[6:0], sda_f};
    end

    // ---------------- register read mux ----------------
    function automatic logic [7:0] getreg(input logic [7:0] a);
        case (a)
            8'd0:    getreg = reg0_o;
            8'd1:    getreg = reg1_o;
            8'd2:    getreg = reg2_o;
            8'd3:    getreg = reg3_o;
            8'd4:    getreg = reg4_i;
            8'd5:    getreg = reg5_i;
            8'd6:    getreg = reg6_i;
            8'd7:    getreg = reg7_i;
            default: getreg = 8'h00;
        endcase
    endfunction

    // ---------------- main protocol FSM ----------------
    state_t     st, nxt;
    logic [3:0] bitcnt;
    logic [7:0] shreg_q;
    logic [7:0] ptr;
    logic       ackv;

    logic [7:0] tx_data;
    assign tx_data = getreg(ptr);

    always_ff @(posedge clk) begin
        if (rst) begin
            st      <= S_IGN;
            nxt     <= S_IGN;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            shreg_q <= 8'h00;
            ptr     <= 8'h00;
            ackv    <= 1'b0;
        end else if (start_ev) begin
            st     <= S_RXADDR;
            bitcnt <= 4'd0;
        end else if (stop_ev) begin
            st     <= S_IGN;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
        end else begin
            case (st)
                S_IGN: begin
                    // nothing: sda_o released, waiting for START
                end

                S_RXADDR, S_RXPTR, S_RXDATA: begin
                    if (rise_ev) begin
                        shreg_q <= nb;
                        bitcnt  <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            bitcnt <= 4'd0;
                            st     <= S_ACK;
                            case (st)
                                S_RXADDR: begin
                                    if (nb[7:1] == 7'h3C) begin
                                        ackv <= 1'b1;
                                        nxt  <= nb[0] ? S_TX : S_RXPTR;
                                    end else begin
                                        ackv <= 1'b0;
                                        nxt  <= S_IGN;
                                    end
                                end
                                S_RXPTR: begin
                                    ptr  <= nb;
                                    ackv <= 1'b1;
                                    nxt  <= S_RXDATA;
                                end
                                default: begin // S_RXDATA
                                    case (ptr)
                                        8'd0: reg0_o <= nb;
                                        8'd1: reg1_o <= nb;
                                        8'd2: reg2_o <= nb;
                                        8'd3: reg3_o <= nb;
                                        default: ;
                                    endcase
                                    ptr  <= ptr + 8'd1;
                                    ackv <= 1'b1;
                                    nxt  <= S_RXDATA;
                                end
                            endcase
                        end
                    end
                end

                S_ACK: begin
                    if (fall_ev) begin
                        sda_o <= ackv ? 1'b0 : 1'b1;
                    end else if (rise_ev) begin
                        st <= S_ACKEND;
                    end
                end

                S_ACKEND: begin
                    if (fall_ev) begin
                        if (nxt == S_TX) begin
                            sda_o   <= tx_data[7];
                            shreg_q <= {tx_data[6:0], 1'b0};
                            bitcnt  <= 4'd1;
                            ptr     <= ptr + 8'd1;
                            st      <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            st     <= nxt;
                        end
                    end
                end

                S_TX: begin
                    if (fall_ev) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;   // release for master ACK/NACK
                            st    <= S_TXACK;
                        end else begin
                            sda_o   <= shreg_q[7];
                            shreg_q <= {shreg_q[6:0], 1'b0};
                            bitcnt  <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (rise_ev) begin
                        nxt <= sda_f ? S_IGN : S_TX;  // low = master ACK
                        st  <= S_ACKEND;
                    end
                end

                default: st <= S_IGN;
            endcase
        end
    end

endmodule
