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
        IDLE, S0, S1, S2, LA, LB, HC, HD, X0, X1, X2
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sh;
    logic        rxack, busy, al, tip, ifl;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [3:0]  bitc;
    logic [16:0] cnt;
    logic        scl_q, sda_q;

    logic [16:0] reload;
    logic        tick;
    logic        acc, wr_cr, go;
    logic        start_det, stop_det;
    logic        sending, arb1, arb2, arb_lost;
    logic        sda_next;
    logic [7:0]  sr;
    logic [7:0]  rdata;

    always_comb begin
        reload = {1'b0, prer} + 17'd1;
        tick   = (cnt == 17'd0);
        acc    = cyc_i && stb_i && !ack_o;
        wr_cr  = acc && we_i && (adr_i == 3'd4);
        go     = wr_cr && ctr[7] && (dat_i[6] || dat_i[5] || dat_i[4]);
        start_det = scl_i && scl_q && !sda_i && sda_q;
        stop_det  = scl_i && scl_q && sda_i && !sda_q;
        sending = cmd_wr ? (bitc != 4'd8) : ((bitc == 4'd8) && cmd_ack);
        arb1 = ((state == HC) || (state == HD)) && scl_i && sda_o && !sda_i && sending;
        arb2 = stop_det && ((state == S0) || (state == S1) || (state == S2) ||
                            (state == LA) || (state == LB) || (state == HC) ||
                            (state == HD));
        arb_lost = arb1 || arb2;
        if (cmd_wr) sda_next = (bitc == 4'd8) ? 1'b1 : sh[7];
        else        sda_next = (bitc == 4'd8) ? cmd_ack : 1'b1;
        sr = {rxack, busy, al, 3'b000, tip, ifl};
        sr[4:2] = 3'b000;
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = ctr;
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr;
            default: rdata = 8'h00;
        endcase
        inta_o = ifl && ctr[6];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sh      <= 8'h00;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            bitc    <= 4'd0;
            cnt     <= 17'd0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            scl_q <= scl_i;
            sda_q <= sda_i;
            ack_o <= acc;

            // bus-based BUSY
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register access
            if (acc) begin
                if (!we_i) dat_o <= rdata;
                else begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) ifl <= 1'b0;
                        end
                        default: ;
                    endcase
                end
            end

            // command accept
            if (go) begin
                tip     <= 1'b1;
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                sh      <= txr;
                bitc    <= 4'd0;
                cnt     <= reload;
                if (dat_i[7]) begin
                    al <= 1'b0;
                    if (!scl_o) begin
                        sda_o <= 1'b1;
                        state <= S0;
                    end else begin
                        state <= S1;
                    end
                end else if (dat_i[5] || dat_i[4]) begin
                    scl_o <= 1'b0;
                    state <= LA;
                end else begin
                    if (!scl_o) begin
                        sda_o <= 1'b0;
                        state <= X0;
                    end else begin
                        state <= X2;
                    end
                end
            end

            // state machine
            if (arb_lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end else begin
                case (state)
                    IDLE: ;
                    S0: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= S1;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    S1: begin
                        if (!scl_i) cnt <= reload;
                        else if (tick) begin
                            sda_o <= 1'b0;
                            state <= S2;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    S2: begin
                        if (tick) begin
                            scl_o <= 1'b0;
                            state <= LA;
                            bitc  <= 4'd0;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    LA: begin
                        if (tick) begin
                            sda_o <= sda_next;
                            state <= LB;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    LB: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= HC;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    HC: begin
                        if (!scl_i) cnt <= reload;
                        else if (tick) begin
                            state <= HD;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    HD: begin
                        if (tick) begin
                            scl_o <= 1'b0;
                            cnt   <= reload;
                            if (bitc != 4'd8) begin
                                bitc <= bitc + 4'd1;
                                if (cmd_wr) sh <= {sh[6:0], 1'b0};
                                else        sh <= {sh[6:0], sda_i};
                                state <= LA;
                            end else begin
                                if (cmd_wr) rxack <= sda_i;
                                else        rxr   <= sh;
                                if (cmd_sto) begin
                                    sda_o <= 1'b0;
                                    state <= X0;
                                end else begin
                                    state <= IDLE;
                                    ifl   <= 1'b1;
                                    tip   <= 1'b0;
                                end
                            end
                        end else cnt <= cnt - 17'd1;
                    end
                    X0: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= X1;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    X1: begin
                        if (!scl_i) cnt <= reload;
                        else if (tick) begin
                            sda_o <= 1'b1;
                            state <= X2;
                            cnt   <= reload;
                        end else cnt <= cnt - 17'd1;
                    end
                    X2: begin
                        if (tick) begin
                            state <= IDLE;
                            ifl   <= 1'b1;
                            tip   <= 1'b0;
                        end else cnt <= cnt - 17'd1;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule
