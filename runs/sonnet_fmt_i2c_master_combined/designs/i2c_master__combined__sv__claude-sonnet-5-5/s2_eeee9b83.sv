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
        IDLE, RS0, RS1, RS2, RS3, BA, BB, BC, BD, ST0, ST1, ST2
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic        hold;
    logic        tip, ifl, al, rxack, busy;
    logic        sda_q, scl_q;

    logic access, first;
    logic tick;
    logic start_det, stop_det;
    logic active, lose1, lose2;
    logic [7:0] sr;

    assign access    = cyc_i & stb_i;
    assign first     = access & ~ack_o;
    assign tick      = (cnt == 16'd0);
    assign start_det = scl_i & scl_q & ~sda_i & sda_q;
    assign stop_det  = scl_i & scl_q & sda_i & ~sda_q;
    assign inta_o    = ifl & ien;
    assign sr        = {rxack, busy, al, 3'b000, tip, ifl};

    assign active = (state != IDLE) && (state != ST0) && (state != ST1) && (state != ST2);
    assign lose1  = ((state == BB) || (state == BC)) && scl_i && !sda_i && sda_o &&
                    ((c_wr && (bitcnt != 4'd8)) || (c_rd && (bitcnt == 4'd8)));
    assign lose2  = stop_det && active;

    always_ff @(posedge clk) begin
        sda_q <= sda_i;
        scl_q <= scl_i;
        if (rst) begin
            prer   <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sh     <= 8'h00;
            cnt    <= 16'hFFFF;
            bitcnt <= 4'd0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            hold   <= 1'b0;
            tip    <= 1'b0;
            ifl    <= 1'b0;
            al     <= 1'b0;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            state  <= IDLE;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= first;

            // bus-derived BUSY
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register access
            if (first) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) ifl <= 1'b0;
                            if (en && (dat_i[6] || dat_i[5] || dat_i[4]) && state == IDLE) begin
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                sh    <= txr;
                                bitcnt <= 4'd0;
                                cnt   <= prer;
                                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                                if (dat_i[7]) al <= 1'b0;
                                if (dat_i[5] || dat_i[4]) begin
                                    if (dat_i[7]) begin
                                        if (hold) begin
                                            state <= RS0;
                                            scl_o <= 1'b0;
                                            sda_o <= 1'b1;
                                        end else begin
                                            state <= RS1;
                                            scl_o <= 1'b1;
                                            sda_o <= 1'b1;
                                        end
                                    end else begin
                                        state <= BA;
                                        scl_o <= 1'b0;
                                        sda_o <= dat_i[4] ? txr[7] : 1'b1;
                                    end
                                end else begin
                                    state <= ST0;
                                    scl_o <= 1'b0;
                                    sda_o <= 1'b0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= {en, ien, 6'b0};
                        3'd3: dat_o <= rxr;
                        3'd4: dat_o <= sr;
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // bit/command engine
            case (state)
                IDLE: cnt <= prer;
                RS0: begin
                    if (tick) begin
                        state <= RS1; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                RS1: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= RS2; sda_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                RS2: begin
                    if (tick) begin
                        state <= RS3; scl_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                RS3: begin
                    if (tick) begin
                        state  <= BA;
                        bitcnt <= 4'd0;
                        sda_o  <= c_wr ? sh[7] : 1'b1;
                        cnt    <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BA: begin
                    if (tick) begin
                        state <= BB; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BB: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= BC; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BC: begin
                    if (tick) begin
                        state <= BD; scl_o <= 1'b0; cnt <= prer;
                        if (bitcnt < 4'd8) begin
                            sh <= {sh[6:0], sda_i};
                            if (bitcnt == 4'd7 && c_rd) rxr <= {sh[6:0], sda_i};
                        end else if (c_wr) begin
                            rxack <= sda_i;
                        end
                    end else cnt <= cnt - 16'd1;
                end
                BD: begin
                    if (tick) begin
                        cnt <= prer;
                        if (bitcnt == 4'd8) begin
                            if (c_sto) begin
                                state <= ST0; sda_o <= 1'b0;
                            end else begin
                                state <= IDLE; hold <= 1'b1; ifl <= 1'b1; tip <= 1'b0;
                            end
                        end else begin
                            state  <= BA;
                            bitcnt <= bitcnt + 4'd1;
                            sda_o  <= (bitcnt == 4'd7) ? (c_wr ? 1'b1 : c_ack)
                                                       : (c_wr ? sh[7] : 1'b1);
                        end
                    end else cnt <= cnt - 16'd1;
                end
                ST0: begin
                    if (tick) begin
                        state <= ST1; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                ST1: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= ST2; sda_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                ST2: begin
                    if (tick) begin
                        state <= IDLE; ifl <= 1'b1; tip <= 1'b0; hold <= 1'b0;
                        scl_o <= 1'b1; sda_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                default: state <= IDLE;
            endcase

            // arbitration lost
            if (lose1 || lose2) begin
                state <= IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                hold  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
                cnt   <= prer;
            end
        end
    end

endmodule
