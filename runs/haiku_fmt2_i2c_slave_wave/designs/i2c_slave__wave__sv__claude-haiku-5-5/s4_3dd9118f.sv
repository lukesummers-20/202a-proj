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
        IDLE,
        ADDR,
        ADDR_ACK,
        ADDR_ACKW,
        RX,
        RX_ACK,
        RX_ACKW,
        TX,
        TX_ACKW,
        TX_ACKF
    } state_t;

    state_t state;

    // synchronizers
    logic scl_ff1, scl_ff2;
    logic sda_ff1, sda_ff2;

    // glitch-filtered signals
    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    // events (one clk pulse each)
    logic scl_rise, scl_fall, start_ev, stop_ev;

    // FSM data
    logic [7:0] shreg;
    logic [7:0] txbyte;
    logic [3:0] bcnt;
    logic       hit;
    logic       rw;
    logic       got_ptr;
    logic [7:0] ptr;
    logic [7:0] rdval;
    logic [7:0] nxt;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = ~sda_f & sda_p & scl_f;
    assign stop_ev  = sda_f & ~sda_p & scl_f;

    // synchronizers and glitch filters
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_ff1 <= 1'b1;
            scl_ff2 <= 1'b1;
            sda_ff1 <= 1'b1;
            sda_ff2 <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_ff1 <= scl;
            scl_ff2 <= scl_ff1;
            sda_ff1 <= sda_i;
            sda_ff2 <= sda_ff1;

            if (scl_ff2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_ff2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_ff2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_ff2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // read multiplexer
    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    // protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            shreg   <= 8'd0;
            txbyte  <= 8'd0;
            bcnt    <= 4'd0;
            hit     <= 1'b0;
            rw      <= 1'b0;
            got_ptr <= 1'b0;
        end else if (start_ev) begin
            state <= ADDR;
            bcnt  <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // ignore everything until START
                end

                ADDR: begin
                    if (scl_rise) begin
                        nxt   = {shreg[6:0], sda_f};
                        shreg <= nxt;
                        bcnt  <= bcnt + 4'd1;
                        if (bcnt == 4'd7) begin
                            hit   <= (nxt[7:1] == 7'h3C);
                            rw    <= nxt[0];
                            state <= ADDR_ACK;
                        end
                    end
                end

                ADDR_ACK: begin
                    if (scl_fall) begin
                        sda_o <= ~hit;
                        state <= ADDR_ACKW;
                    end
                end

                ADDR_ACKW: begin
                    if (scl_fall) begin
                        if (!hit) begin
                            state <= IDLE;
                            sda_o <= 1'b1;
                        end else if (rw) begin
                            state  <= TX;
                            txbyte <= rdval;
                            sda_o  <= rdval[7];
                            bcnt   <= 4'd0;
                        end else begin
                            state   <= RX;
                            sda_o   <= 1'b1;
                            bcnt    <= 4'd0;
                            got_ptr <= 1'b0;
                        end
                    end
                end

                RX: begin
                    if (scl_rise) begin
                        nxt   = {shreg[6:0], sda_f};
                        shreg <= nxt;
                        bcnt  <= bcnt + 4'd1;
                        if (bcnt == 4'd7) begin
                            state <= RX_ACK;
                        end
                    end
                end

                RX_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= RX_ACKW;
                    end
                end

                RX_ACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        bcnt  <= 4'd0;
                        state <= RX;
                        if (!got_ptr) begin
                            ptr     <= shreg;
                            got_ptr <= 1'b1;
                        end else begin
                            if (ptr[7:2] == 6'd0) begin
                                case (ptr[1:0])
                                    2'd0: reg0_o <= shreg;
                                    2'd1: reg1_o <= shreg;
                                    2'd2: reg2_o <= shreg;
                                    default: reg3_o <= shreg;
                                endcase
                            end
                            ptr <= ptr + 8'd1;
                        end
                    end
                end

                TX: begin
                    if (scl_rise) begin
                        bcnt <= bcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= TX_ACKW;
                        end else begin
                            sda_o <= txbyte[3'd7 - bcnt[2:0]];
                        end
                    end
                end

                TX_ACKW: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            state <= IDLE;
                        end else begin
                            state <= TX_ACKF;
                        end
                    end
                end

                TX_ACKF: begin
                    if (scl_fall) begin
                        txbyte <= rdval;
                        sda_o  <= rdval[7];
                        bcnt   <= 4'd0;
                        state  <= TX;
                    end
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
