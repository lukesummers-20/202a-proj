module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) rp <= rp + 2'd1;
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end
endmodule

module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);
    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [10:0] cnt, half_m1;
    logic [3:0]  ec;
    logic [1:0]  tcnt;
    logic [7:0]  sh, rx;

    logic spe, cpol, cpha, spie;
    logic [1:0] icnt;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];

    logic acc;
    assign acc = cyc_i && stb_i && !ack_o;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: half_m1 = 11'd0;
            4'b0001: half_m1 = 11'd1;
            4'b0010: half_m1 = 11'd3;
            4'b0011: half_m1 = 11'd15;
            4'b0100: half_m1 = 11'd31;
            4'b0101: half_m1 = 11'd7;
            4'b0110: half_m1 = 11'd63;
            4'b0111: half_m1 = 11'd127;
            4'b1000: half_m1 = 11'd255;
            4'b1001: half_m1 = 11'd511;
            4'b1010: half_m1 = 11'd1023;
            4'b1011: half_m1 = 11'd2047;
            default: half_m1 = 11'd0;
        endcase
    end

    // FIFOs
    logic [7:0] wf_dout, rf_dout;
    logic       wf_empty, wf_full, rf_empty, rf_full;
    logic       wf_push, wf_pop, rf_push, rf_pop;

    assign wf_push = acc && we_i && (adr_i == 2'd2) && spe;
    assign wf_pop  = spe && (state == S_IDLE) && !wf_empty;
    assign rf_push = spe && (state == S_DONE);
    assign rf_pop  = acc && !we_i && (adr_i == 2'd2);

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(!spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .empty(wf_empty), .full(wf_full)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(!spe),
        .push(rf_push), .pop(rf_pop), .din(rx),
        .dout(rf_dout), .empty(rf_empty), .full(rf_full)
    );

    assign inta_o = spif && spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            state  <= S_IDLE;
            cnt    <= 11'd0;
            ec     <= 4'd0;
            tcnt   <= 2'd0;
            sh     <= 8'h00;
            rx     <= 8'h00;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= acc;

            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        default: dat_o <= sper;
                    endcase
                end
            end

            if (!spe) begin
                spif  <= 1'b0;
                wcol  <= 1'b0;
                state <= S_IDLE;
                cnt   <= 11'd0;
                ec    <= 4'd0;
                tcnt  <= 2'd0;
                sck_o <= 1'b0;
            end else begin
                // flag clears / collision
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (acc && we_i && adr_i == 2'd2 && wf_full) wcol <= 1'b1;

                if (state == S_IDLE) sck_o <= cpol;

                case (state)
                    S_IDLE: begin
                        if (!wf_empty) begin
                            sh    <= wf_dout;
                            if (!cpha) mosi_o <= wf_dout[7];
                            cnt   <= half_m1;
                            ec    <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            sck_o <= ~sck_o;
                            cnt   <= half_m1;
                            ec    <= ec + 4'd1;
                            if (!cpha) begin
                                if (!ec[0]) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    sh     <= {sh[6:0], 1'b0};
                                    mosi_o <= sh[6];
                                end
                            end else begin
                                if (!ec[0]) begin
                                    if (ec == 4'd0) begin
                                        mosi_o <= sh[7];
                                    end else begin
                                        sh     <= {sh[6:0], 1'b0};
                                        mosi_o <= sh[6];
                                    end
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end
                            if (ec == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    S_DONE: begin
                        if (tcnt == icnt) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
