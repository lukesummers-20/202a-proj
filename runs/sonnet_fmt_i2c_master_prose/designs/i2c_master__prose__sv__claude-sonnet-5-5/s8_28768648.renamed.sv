module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

    typedef enum logic [3:0] {
        IDLE, RSA, SETUP, SDOWN,
        B0, B1, B2, B3, B4,
        SP0A, SP0B, SP1, SP2
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, if_flag_q;
    logic        held;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [7:0]  shreg;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        scl_q, sda_q;

    logic        access;
    logic        start_det, stop_det;
    logic        wait_state, tick;
    logic        in_stop_seq;
    logic        arb_lost;
    logic [7:0]  sr;
    logic [7:0]  rdata;
    logic        has_cmd;

    assign inta_o = if_flag_q & ien;
    assign sr     = {rxack, busy, al, 3'b000, tip, if_flag_q} & 8'hFF;

    always_comb begin
        access      = cyc_i && stb_i && !ack_o;
        start_det   = scl_i && scl_q && sda_q && !sda_i;
        stop_det    = scl_i && scl_q && !sda_q && sda_i;
        wait_state  = (state == B3) || (state == SETUP) || (state == SP1);
        tick        = wait_state ? (scl_i && (cnt == 16'd0)) : (cnt == 16'd0);
        in_stop_seq = (state == SP0A) || (state == SP0B) || (state == SP1) || (state == SP2);
        arb_lost    = 1'b0;
        if (state != IDLE) begin
            if (stop_det && !in_stop_seq)
                arb_lost = 1'b1;
            if (state == B3 && tick && sda_o && !sda_i &&
                ((cmd_wr && bitcnt != 4'd8) || (cmd_rd && bitcnt == 4'd8)))
                arb_lost = 1'b1;
        end
        has_cmd = dat_i[6] | dat_i[5] | dat_i[4];
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b000000};
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            prer    <= 16'hFFFF;
            en      <= 1'b0;
            ien     <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            if_flag_q     <= 1'b0;
            held    <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            shreg   <= 8'h00;
            bitcnt  <= 4'd0;
            cnt     <= 16'd0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            dat_o   <= 8'h00;
            ack_o   <= 1'b0;
        end else begin
            scl_q <= scl_i;
            sda_q <= sda_i;
            ack_o <= access;

            // bus-level BUSY tracking
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // counter
            if (state != IDLE) begin
                if (wait_state && !scl_i) cnt <= prer;
                else if (cnt == 16'd0)    cnt <= prer;
                else                      cnt <= cnt - 16'd1;
            end

            // register access
            if (access) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) if_flag_q <= 1'b0;
                            if (en && state == IDLE && has_cmd) begin
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                shreg   <= txr;
                                bitcnt  <= 4'd0;
                                cnt     <= prer;
                                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                                if (dat_i[7]) begin
                                    al <= 1'b0;
                                    if (held) begin
                                        state <= RSA;
                                        sda_o <= 1'b1;
                                    end else begin
                                        state <= SETUP;
                                        sda_o <= 1'b1;
                                        scl_o <= 1'b1;
                                    end
                                end else if (dat_i[5] | dat_i[4]) begin
                                    state <= B0;
                                    scl_o <= 1'b0;
                                end else begin
                                    state <= SP0A;
                                    scl_o <= 1'b0;
                                    sda_o <= 1'b0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // state machine
            if (state != IDLE) begin
                if (arb_lost) begin
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    state <= IDLE;
                    tip   <= 1'b0;
                    al    <= 1'b1;
                    if_flag_q   <= 1'b1;
                    held  <= 1'b0;
                end else if (tick) begin
                    case (state)
                        RSA: begin
                            scl_o <= 1'b1;
                            state <= SETUP;
                        end
                        SETUP: begin
                            sda_o <= 1'b0;
                            state <= SDOWN;
                        end
                        SDOWN: begin
                            scl_o <= 1'b0;
                            state <= B0;
                        end
                        B0: begin
                            if (cmd_wr) sda_o <= (bitcnt == 4'd8) ? 1'b1 : shreg[7];
                            else        sda_o <= (bitcnt == 4'd8) ? cmd_ack : 1'b1;
                            state <= B1;
                        end
                        B1: state <= B2;
                        B2: begin
                            scl_o <= 1'b1;
                            state <= B3;
                        end
                        B3: begin
                            if (bitcnt != 4'd8) shreg <= {shreg[6:0], sda_i};
                            if (cmd_rd && bitcnt == 4'd7) rxr <= {shreg[6:0], sda_i};
                            if (cmd_wr && bitcnt == 4'd8) rxack <= sda_i;
                            state <= B4;
                        end
                        B4: begin
                            scl_o <= 1'b0;
                            if (bitcnt == 4'd8) begin
                                bitcnt <= 4'd0;
                                if (cmd_sto) begin
                                    sda_o <= 1'b0;
                                    state <= SP0A;
                                end else begin
                                    state <= IDLE;
                                    tip   <= 1'b0;
                                    if_flag_q   <= 1'b1;
                                    held  <= 1'b1;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                                state  <= B0;
                            end
                        end
                        SP0A: state <= SP0B;
                        SP0B: begin
                            scl_o <= 1'b1;
                            state <= SP1;
                        end
                        SP1: begin
                            sda_o <= 1'b1;
                            state <= SP2;
                        end
                        SP2: begin
                            state <= IDLE;
                            tip   <= 1'b0;
                            if_flag_q   <= 1'b1;
                            held  <= 1'b0;
                        end
                        default: state <= IDLE;
                    endcase
                end
            end
        end
    end

endmodule
