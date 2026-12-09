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
        ST_IDLE, ST_HOLD, ST_R0, ST_R1, ST_S1, ST_S2,
        ST_BA, ST_BB, ST_BC, ST_BD, ST_Q1, ST_Q2, ST_Q3, ST_Q4
    } state_t;

    typedef struct packed {
        logic sta;
        logic sto;
        logic rd;
        logic wr;
        logic ack;
    } cmd_t;

    state_t      state;
    cmd_t        cmd;
    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sr;
    logic        rxack, busy, al, tip, iflag;
    logic [15:0] cnt;
    logic [3:0]  bitc;
    logic        hold;
    logic        sda_d, scl_d;

    logic en, ien;
    assign en  = ctr[7];
    assign ien = ctr[6];

    logic acc, cr_wr, cmd_go;
    assign acc    = cyc_i & stb_i & ~ack_o;
    assign cr_wr  = acc & we_i & (adr_i == 3'd4);
    assign cmd_go = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]);

    logic cnt_z;
    assign cnt_z = (cnt == 16'd0);

    logic start_det, stop_det;
    assign start_det = scl_i & scl_d & sda_d & ~sda_i;
    assign stop_det  = scl_i & scl_d & ~sda_d & sda_i;

    logic active, gen_stop, arb_bit, arb_lost;
    assign active   = (state != ST_IDLE) && (state != ST_HOLD);
    assign gen_stop = (state == ST_Q3) || (state == ST_Q4);
    assign arb_bit  = ((state == ST_BC) || (state == ST_BD)) & scl_i & sda_o & ~sda_i &
                      (((bitc < 4'd8) & cmd.wr) | ((bitc == 4'd8) & cmd.rd));
    assign arb_lost = arb_bit | (stop_det & active & ~gen_stop);

    logic bitval;
    always_comb begin
        if (bitc < 4'd8) bitval = cmd.wr ? sr[7] : 1'b1;
        else             bitval = cmd.wr ? 1'b1  : cmd.ack;
    end

    logic [7:0] rd_mux;
    always_comb begin
        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = ctr;
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_mux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            iflag  <= 1'b0;
            state  <= ST_IDLE;
            cmd    <= '0;
            cnt    <= 16'd0;
            bitc   <= 4'd0;
            sr     <= 8'h00;
            hold   <= 1'b0;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            sda_d  <= 1'b1;
            scl_d  <= 1'b1;
        end else begin
            sda_d  <= sda_i;
            scl_d  <= scl_i;
            ack_o  <= acc;
            if (acc) dat_o <= rd_mux;
            inta_o <= iflag & ien;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register writes
            if (acc & we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= dat_i;
                    3'd3: txr        <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) iflag <= 1'b0;
                        if (dat_i[7]) al    <= 1'b0;
                    end
                    default: ;
                endcase
            end

            if (cmd_go) begin
                cmd  <= '{sta: dat_i[7], sto: dat_i[6], rd: dat_i[5], wr: dat_i[4], ack: dat_i[3]};
                tip  <= dat_i[5] | dat_i[4];
                bitc <= 4'd0;
                cnt  <= prer;
                sr   <= txr;
                if (dat_i[7]) begin
                    if (hold) begin
                        state <= ST_R0;
                        scl_o <= 1'b0;
                    end else begin
                        state <= ST_S1;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= ST_BA;
                    scl_o <= 1'b0;
                end else begin
                    state <= ST_Q1;
                    scl_o <= 1'b0;
                end
            end else if (!en) begin
                state <= ST_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                hold  <= 1'b0;
            end else if (arb_lost) begin
                state <= ST_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                hold  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                iflag <= 1'b1;
            end else begin
                case (state)
                    ST_IDLE: begin
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                    ST_HOLD: begin
                        scl_o <= 1'b0;
                    end
                    ST_R0: begin
                        if (cnt_z) begin
                            state <= ST_R1;
                            sda_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_R1: begin
                        if (cnt_z) begin
                            state <= ST_S1;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_S1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_z) begin
                            state <= ST_S2;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_S2: begin
                        if (cnt_z) begin
                            state <= ST_BA;
                            scl_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_BA: begin
                        if (cnt_z) begin
                            state <= ST_BB;
                            sda_o <= bitval;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_BB: begin
                        if (cnt_z) begin
                            state <= ST_BC;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_BC: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_z) begin
                            if (bitc < 4'd8) sr <= {sr[6:0], sda_i};
                            if ((bitc == 4'd7) && cmd.rd) rxr <= {sr[6:0], sda_i};
                            if ((bitc == 4'd8) && cmd.wr) rxack <= sda_i;
                            state <= ST_BD;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_BD: begin
                        if (cnt_z) begin
                            scl_o <= 1'b0;
                            cnt   <= prer;
                            if (bitc == 4'd8) begin
                                if (cmd.sto) begin
                                    state <= ST_Q1;
                                end else begin
                                    state <= ST_HOLD;
                                    hold  <= 1'b1;
                                    tip   <= 1'b0;
                                    iflag <= 1'b1;
                                end
                            end else begin
                                bitc  <= bitc + 4'd1;
                                state <= ST_BA;
                            end
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_Q1: begin
                        if (cnt_z) begin
                            state <= ST_Q2;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_Q2: begin
                        if (cnt_z) begin
                            state <= ST_Q3;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_Q3: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_z) begin
                            state <= ST_Q4;
                            sda_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                    ST_Q4: begin
                        if (cnt_z) begin
                            state <= ST_IDLE;
                            hold  <= 1'b0;
                            tip   <= 1'b0;
                            iflag <= 1'b1;
                        end else cnt <= cnt - 16'd1;
                    end
                    default: begin
                        state <= ST_IDLE;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
